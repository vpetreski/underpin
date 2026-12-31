# frozen_string_literal: true

require_relative "applicants"
require_relative "client"
require_relative "lever"

# What happens in an agency all day, over HTTP only. Each journey is one business: an agent takes in the application and
# asks for quotes, somebody looks at them a few seconds later, and some go on: a new date, a bind, two binds at once, an
# agent that tries to bind, somebody who asks for an application of the other agency.
class Journeys
  # Which of twenty businesses does what. The others end after the look at their quotes.
  ENDINGS = { 0 => :old_door, 10 => :old_door, 1 => :new_date, 11 => :new_date, 2 => :bind, 5 => :bind, 12 => :bind, 15 => :bind,
              3 => :bind_twice, 4 => :agent_binds, 6 => :other_agency }.freeze
  LOOK_AFTER = 6 # seconds; the carriers have answered by then, or not
  REFRESH = 120
  AUTHORITY = 50_000 # dollars; above that the agency has to ask the carrier

  OLD_NAMES = {
    "LOB" => :line, "State" => :state, "NAICS" => :class_code, "EffDate" => :effective_on, "Renewal" => :kind, "AnnualRevenue" => :revenue,
    "Payroll" => :payroll, "NumEmployees" => :employees, "PowerUnits" => :power_units, "DateEstablished" => :founded_on, "OwnedSince" => :owned_since,
    "YearsExperience" => :owner_trade_years, "NumLosses" => :loss_count_3y, "LossAmount" => :loss_total_3y, "BldgCoverage" => :building_cover,
    "Sprinklers" => :sprinklered, "PriorWC" => :has_prior_wc, "YearBuilt" => :year_built, "SystemsUpdated" => :systems_updated_on, "FeetToCoast" => :coast_feet,
    "PctOnline" => :online_pct, "PctLiquor" => :liquor_pct
  }.freeze
  OLD_WORDS = { "accept" => "YES", "refer" => "MAYBE", "decline" => "NO", "not_offered" => "N/A", "needs_answer" => "NEED INFO" }.freeze

  attr_reader :log, :asked, :seen, :counts
  attr_accessor :rulebooks

  def initialize(load, seed: 20_270_101, people: nil)
    @load = load
    @log = Log.new
    @client = Client.new(@log)
    @people = people || Person.all(@client)
    @sellers = @people.select { |person| person.seller? && Lever::AGENCIES.include?(person.agency) }.each { |person| person.sign_in.refresh }
    @applicants = Applicants.new(seed)
    @rulebooks = [Rules::FIRST]
    @lock = Mutex.new
    @asked = {}  # application => agency: everybody who has a right to an answer
    @seen = {}   # quote => what the client saw first
    @counts = Hash.new(0)
    @refresh = Thread.new { loop { sleep REFRESH; @sellers.each(&:refresh) } }
  end

  def person(agency, role) = @people.find { |one| one.agency == agency && one.role == role }

  def begin(number, due)
    seller = @sellers[number % @sellers.size]
    ending = ENDINGS[number / @sellers.size % 20]
    applicant = @applicants[number]
    return old_door(seller, number, applicant, due) if ending == :old_door

    body = { business_name: "#{seller.agency} client #{number}", **applicant }
    made = v2(seller, :create, :Post, "applications", due:, body:, expect: [201])
    id = made.body["id"] or return

    after(0.1) { |then_due| quotes(seller, id, applicant, then_due) && look(seller, id, applicant, ending) }
  end

  def close = @refresh.kill

  private

  def after(seconds, &) = Load.now.then { |now| @load.at(now + seconds) { yield(now + seconds) } }
  def count(name, number = 1) = @lock.synchronize { @counts[name] += number }

  def v2(seller, kind, method, path, due: Load.now, as: :agent, body: nil, expect: [200], &)
    headers = seller.bearer(as)
    headers = headers.merge("Idempotency-Key" => SecureRandom.uuid) if method == :Post
    @client.ask(kind, method, "/api/v2/#{path}", due:, headers:, body:, expect:, &)
  end

  def quotes(seller, id, applicant, due)
    answer = v2(seller, :quotes, :Post, "applications/#{id}/quotes", due:, body: {}, expect: [202]) { |got| wrong(got.body["carriers"], applicant) }
    @lock.synchronize { @asked[id] = seller.agency } if answer.status == 202
    answer.status == 202
  end

  # Compares every answer with what the rules say. => what is wrong, or nil
  def wrong(lines, applicant)
    return if lines.nil?
    return "answers from #{lines.size} carriers" unless lines.map { |line| line["carrier"] }.sort == Rules::CARRIERS.sort

    count(:answers, lines.size)
    lines.each do |line|
      book = line["rulebook"]
      return "an answer from the rulebook #{book.to_s[0, 8]}" unless rulebooks.include?(book)

      given = line.values_at("outcome", "field")
      return "#{line["carrier"]} answered #{given.compact.join(" ")}" unless right?(given, book, applicant, line["carrier"])
      next if book == Rules::FIRST

      count(:answers_of_later_rules)
      count(:answers_changed_on_purpose) unless right?(given, Rules::FIRST, applicant, line["carrier"])
    end
    nil
  end

  # Around midnight either day may have been the day of the answer.
  def right?(given, book, applicant, carrier)
    [Time.now.utc.to_date, (Time.now.utc - 15).to_date].uniq.any? { |day| Rules.answer(book, { **applicant, carrier:, quoted_on: day }) == given }
  end

  def look(seller, id, applicant, ending)
    after(LOOK_AFTER) do |due|
      found = v2(seller, :read, :Get, "applications/#{id}/quotes", due:).body.fetch("quotes", [])
      remember(found)
      send(ending, seller, id, applicant, found) if ending
    end
  end

  def remember(found)
    facts = found.to_h { |quote| [quote["id"], quote.slice("carrier", "outcome", "reason", "rulebook", "application_version")] }
    @lock.synchronize { @seen = facts.merge(@seen) }
  end

  def new_date(seller, id, applicant, _found)
    changed = { **applicant, effective_on: applicant[:effective_on] + 14 }
    return if v2(seller, :change, :Patch, "applications/#{id}", body: changed.slice(:effective_on)).status != 200

    count(:dates_changed)
    after(0.1) { |due| quotes(seller, id, changed, due) && look(seller, id, changed, nil) }
  end

  def other_agency(seller, id, _applicant, _found)
    stranger = @sellers.find { |one| one != seller }
    v2(stranger, :other_agency, :Get, "applications/#{id}", expect: [404])
    count(:strangers_refused)
  end

  def agent_binds(seller, _id, _applicant, found)
    quote = bindable(found).first or return
    refused = v2(seller, :agent_binds, :Post, "quotes/#{quote["id"]}/bind", body: { confirmation: confirmation(seller, quote) }, expect: [403])
    count(:agents_tried)
    count(:agents_refused) if refused.body["code"] == "agent_cannot_bind"
  end

  def bind(seller, _id, _applicant, found)
    quote = bindable(found).first or return
    bound = v2(seller, :bind, :Post, "quotes/#{quote["id"]}/bind", as: :person, body: { confirmation: confirmation(seller, quote) }, expect: [201])
    count(:bound) if bound.status == 201
  end

  # Two people press at the same moment, for two carriers. One of them gets the policy.
  def bind_twice(seller, _id, _applicant, found)
    pair = bindable(found).first(2)
    return if pair.size < 2

    signed = pair.map { |quote| [quote, confirmation(seller, quote)] }
    statuses = []
    due = Load.now + 0.2
    signed.each do |quote, confirmation|
      @load.at(due) do
        v2(seller, :bind, :Post, "quotes/#{quote["id"]}/bind", due:, as: :person, body: { confirmation: }, expect: [201, 409]) do |got|
          both = @lock.synchronize { statuses << [got.status, got.body["code"]] }
          "two binds at once ended as #{both}" if both.size == 2 && both.sort_by(&:first) != [[201, nil], [409, "application_bound"]]
        end
      end
    end
    count(:bound_at_once)
  end

  def bindable(found) = found.select { |quote| quote["status"] == "bindable" && quote["premium"] <= AUTHORITY }

  def confirmation(seller, quote)
    @client.ask(:confirmation, :Get, "/quotes/#{quote["id"]}/confirmation.json", headers: { "Cookie" => seller.cookie }).body["confirmation"]
  end

  # The API of many years ago. Its clients see neither the switch nor the service.
  def old_door(seller, number, applicant, due)
    submission = { "BusinessName" => "#{seller.agency} client #{number}", **OLD_NAMES.transform_values { |name| old_form(name, applicant[name]) } }
    made = v1(seller, :v1_create, :Post, "submissions", due:, body: { submission: })
    id = made.body["SubmissionID"] or return

    after(0.1) do |then_due|
      got = v1(seller, :v1_quotes, :Post, "submissions/#{id}/get_quotes", due: then_due, body: {}) { |answer| old_wrong(answer.body["Results"], applicant) }
      next unless got.body["success"]

      @lock.synchronize { @asked[id] = seller.agency }
      after(LOOK_AFTER) { |look_due| v1(seller, :v1_read, :Get, "submissions/#{id}/quotes", due: look_due) }
    end
  end

  # Every answer of the old door is a 200; whether it went well stands inside.
  def v1(seller, kind, method, path, due:, body: nil)
    @client.ask(kind, method, "/api/v1/#{path}", due:, headers: seller.v1, body:) do |got|
      got.body["success"] ? (yield(got) if block_given?) : got.body["error_code"].to_s
    end
  end

  def old_wrong(lines, applicant)
    return "answers from #{Array(lines).size} carriers" unless Array(lines).size == Rules::CARRIERS.size

    count(:answers, lines.size)
    lines.each do |line|
      carrier = line["Carrier"].downcase
      fits = rulebooks.any? { |book| OLD_WORDS.any? { |word, old| old == line["Result"] && right?([word, word == "needs_answer" ? line["Msg"].downcase : nil], book, applicant, carrier) } }
      return "#{carrier} answered #{line["Result"]} at the old door" unless fits
    end
    nil
  end

  def old_form(name, value)
    case value
    when nil then ""
    when true, false then value ? "Y" : "N"
    when Date then value.strftime("%m/%d/%Y")
    else name == :kind ? (value == "renewal" ? "Y" : "N") : value.to_s
    end
  end
end
