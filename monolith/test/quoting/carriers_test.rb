# frozen_string_literal: true

require "test_helper"

class CarriersTest < ActiveSupport::TestCase
  setup do
    @agency = make_agency
    @application = make_application(@agency)
  end

  test "six carriers that time out, answer twice and correct themselves give six quotes" do
    quotes = make_quotes(@agency, @application)
    assert_equal Appetite::Fields::CARRIERS.map(&:to_s).sort, quotes.keys.sort
    assert_equal 6, audit(@agency, "quote.issued").size
    assert_equal [2, 1], [quotes["velloway"].version, audit(@agency, "quote.corrected").size]
    assert_equal ["quoted"], statuses.values.uniq
    assert_equal 2, within(@agency) { Quoting::QuoteRequest.find_by!(carrier: "tarnsey").attempts }
  end

  test "asking twice asks the carriers once, and another cover is another quote" do
    make_quotes(@agency, @application)
    assert_no_difference(-> { quote_count }) { make_quotes(@agency, @application) }
    decisions = Quoting::Quotes.prepare(@agency.actor, @application.id)
    Quoting::Quotes.request(@agency.actor, @application.id, decisions, cover_limit: 2_000_000)
    assert_difference(-> { quote_count }, 6) { run_outbox(@agency) }
  end

  test "a carrier that never answers is given up, and can be asked again" do
    calls = []
    Quoting::Engines.carriers = Quoting::SimulatedCarriers::ALL.merge("larkmoor" => ->(asked) { calls << asked.reference; raise Quoting::SimulatedCarriers::TimedOut })
    refute make_quotes(@agency, @application).key?("larkmoor")
    assert_equal ["timed_out", 4, 1], [statuses["larkmoor"], calls.size, calls.uniq.size]
    Quoting::Engines.carriers = nil
    assert make_quotes(@agency, @application).key?("larkmoor")
  end

  test "a job is tried again when its connection or its query is cut off, and when the database is not back yet" do
    cut_off = ->(how) { Access::Record.lease_connection.exec_query("select #{how}(pg_backend_pid()), pg_sleep(1)") }
    { "larkmoor" => -> { cut_off.("pg_terminate_backend") }, "velloway" => -> { cut_off.("pg_cancel_backend") },
      "tarnsey" => -> { raise ActiveRecord::ConnectionNotEstablished } }.each do |carrier, trouble|
      calls = 0
      Quoting::Engines.carriers = Quoting::SimulatedCarriers::ALL.merge(carrier => lambda do |asked|
        trouble.call if (calls += 1) == 1
        Quoting::SimulatedCarriers::ALL.fetch(carrier).call(asked)
      ensure
        # As a worker does after each job.
        ActiveRecord::Base.connection_handler.clear_active_connections!
      end)
      application = make_application(@agency)
      Quoting::Quotes.request(@agency.actor, application.id, Quoting::Quotes.prepare(@agency.actor, application.id))
      # First handed over, then done, as with real workers: the job has no transaction around it.
      Access::Outbox.relay(@agency.id)
      5.times { perform_enqueued_jobs }
      assert quotes_of(@agency, application).key?(carrier), carrier
      assert_operator calls, :>, 1
    end
  end

  test "a request whose job was lost is asked again after a while, and not before" do
    Quoting::Quotes.request(@agency.actor, @application.id, Quoting::Quotes.prepare(@agency.actor, @application.id))
    Access::Outbox.relay(@agency.id)
    clear_enqueued_jobs
    Quoting::AskAgainJob.perform_now
    assert_equal 0, Access::Outbox.relay(@agency.id), "a retry may still be on its way"

    within(@agency) { Quoting::QuoteRequest.update_all(updated_at: 16.minutes.ago) }
    2.times { Quoting::AskAgainJob.perform_now }
    assert_equal 6, within(@agency) { Access::OutboxEvent.where(published_at: nil).count }
    run_outbox(@agency)
    assert_equal ["quoted"], statuses.values.uniq
  end

  test "answers that come late, in the wrong order and at the same time make one quote with the newest price" do
    Quoting::Quotes.request(@agency.actor, @application.id, Quoting::Quotes.prepare(@agency.actor, @application.id))
    id = within(@agency) { Quoting::QuoteRequest.find_by!(carrier: "larkmoor").id }
    answers = [3, 1, 2, 3, 1, 2].map { |revision| Quoting::SimulatedCarriers::CarrierAnswer.new(id: "Q", revision:, premium: 1_000 + revision) }
    answers.map do |answer|
      Thread.new do
        Quoting::RecordCarrierAnswer.call(@agency.id, id, answer)
      ensure
        ActiveRecord::Base.connection_handler.clear_active_connections!
      end
    end.each(&:join)
    quotes = quotes_of(@agency, @application)
    assert_equal [["larkmoor"], 1_003, 3], [quotes.keys, quotes["larkmoor"].premium, quotes["larkmoor"].version]
    assert_equal 1, audit(@agency, "quote.issued").size
  end

  test "who declines is not asked, nor is a carrier without an appointment, and nobody without a license" do
    Quoting::Engines.legacy = ->(facts) { facts.carrier == :fennimoor ? StandIns::DECLINE.call(facts) : StandIns::ACCEPT.call(facts) }
    agency = make_agency(appointed: %w[larkmoor fennimoor])
    application = make_application(agency)
    lines = Quoting::Quotes.request(agency.actor, application.id, Quoting::Quotes.prepare(agency.actor, application.id)).to_h { |line| [line.carrier, line.request] }
    assert_equal({ "larkmoor" => "waiting", "fennimoor" => "not_asked", "velloway" => "not_appointed" }, lines.slice("larkmoor", "fennimoor", "velloway"))

    texas = make_application(agency, state: "TX")
    assert_refused(:license_missing) { Quoting::Quotes.request(agency.actor, texas.id, Quoting::Quotes.prepare(agency.actor, texas.id)) }
  end

  test "a changed effective date withdraws the quotes given for the old one, also one that arrives afterwards" do
    old = make_quotes(@agency, @application).fetch("larkmoor")
    Intake::Applications.change(@agency.actor, @application.id, effective_on: 45.days.from_now.to_date.iso8601)
    assert_equal ["withdrawn", old.premium, old.rulebook], Quoting::Quotes.find(@agency.actor, old.id).then { |quote| [quote.status, quote.premium, quote.rulebook] }
    assert_empty quotes_of(@agency, @application)

    fresh = make_application(@agency)
    Quoting::Quotes.request(@agency.actor, fresh.id, Quoting::Quotes.prepare(@agency.actor, fresh.id))
    request = within(@agency) { Quoting::QuoteRequest.find_by!(application_id: fresh.id, carrier: "larkmoor").id }
    Intake::Applications.change(@agency.actor, fresh.id, effective_on: 45.days.from_now.to_date.iso8601)
    Quoting::RecordCarrierAnswer.call(@agency.id, request, Quoting::SimulatedCarriers::CarrierAnswer.new(id: "Q", revision: 1, premium: 900))
    assert_empty quotes_of(@agency, fresh)
    assert_equal ["withdrawn"], within(@agency) { Quoting::QuoteRow.where(application_id: fresh.id).ids }.map { |id| Quoting::Quotes.find(@agency.actor, id).status }
  end

  test "a list of quotes loads its application once" do
    make_quotes(@agency, @application)
    loaded = 0
    count = ->(event) { loaded += 1 if event.payload[:sql].include?('FROM "applications"') }
    ActiveSupport::Notifications.subscribed(count, "sql.active_record") { assert_equal 6, quotes_of(@agency, @application).size }
    assert_equal 1, loaded
  end

  test "a referral has no price" do
    quote = make_quotes(@agency, make_application(@agency)).fetch("dunmarrow")
    assert_equal ["bindable", true], [quote.status, quote.premium.positive?]
    Quoting::Engines.legacy = ->(_facts) { { outcome: :refer, field: nil, reason: :surplus_lines } }
    quote = make_quotes(@agency, make_application(@agency)).fetch("dunmarrow")
    assert_equal ["referred", nil], [quote.status, quote.premium]
  end

  private

  def quote_count = within(@agency) { Quoting::QuoteRow.count }
  def statuses = within(@agency) { Quoting::QuoteRequest.pluck(:carrier, :status).to_h }
end
