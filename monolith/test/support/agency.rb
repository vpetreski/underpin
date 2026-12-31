# frozen_string_literal: true

# Makes agencies the way an operator would: as the owner of the tables. The application may not create a tenant.
module Agency
  PASSWORD = "correct horse battery"
  Made = Data.define(:id, :slug, :email, :actor, :token, :client_id, :client_secret)

  def self.owner
    @owner ||= {}
    @owner[Process.pid] ||= PG.connect(host: ENV.fetch("DATABASE_HOST"), dbname: "underpin", user: "underpin_owner", password: ENV.fetch("OWNER_PASSWORD"))
  end

  def within(agency, &) = Access::Tenancy.within(agency.id, &)

  def make_agency(licences: [%w[NY bop], %w[NY gl]], appointed: Appetite::Fields::CARRIERS.map(&:to_s), authority: 50_000)
    slug = "agency-#{SecureRandom.hex(6)}"
    id = Agency.owner.exec_params("insert into tenants (slug, name, created_at, updated_at) values ($1, $1, now(), now()) returning id", [slug])[0]["id"].to_i
    secret = SecureRandom.hex(16)
    Access::Tenancy.within(id) do
      user = Access::User.create!(email: "ana@#{slug}.example", name: "Ana", password_digest: BCrypt::Password.create(PASSWORD, cost: 4))
      licences.each { |state, line| Access::Licence.create!(user_id: user.id, state:, line:, number: "L1", expires_on: 1.year.from_now) }
      appointed.each { |carrier| Access::Appointment.create!(carrier:) }
      appointed.product(%w[bop gl]).each { |carrier, line| Access::BindingAuthority.create!(carrier:, line:, max_premium: authority) } if authority
      Access::Agent.create!(client_id: "agent-#{slug}", name: "Quoting agent", secret_digest: Access::Agent.digest(secret), scopes: Access::Actor::AGENT_SCOPES)
    end
    actor, token = Access::Sessions.sign_in(agency: slug, email: "ana@#{slug}.example", password: PASSWORD)
    Made.new(id:, slug:, email: "ana@#{slug}.example", actor:, token:, client_id: "agent-#{slug}", client_secret: secret)
  end

  def restaurant(**changes)
    { business_name: "Bea's Bistro", line: "bop", state: "NY", class_code: "2022-722511", kind: "new_business", effective_on: 30.days.from_now.to_date.iso8601,
      revenue: 800_000, payroll: 200_000, employees: 9, founded_on: "2015-04-01", owned_since: "2015-04-01", owner_trade_years: 12, loss_count_3y: 0,
      loss_total_3y: 0, building_cover: false, online_pct: 0, liquor_pct: 20, **changes }
  end

  def make_application(agency, **changes) = Intake::Applications.create(agency.actor, restaurant(**changes))

  # Asks every carrier and lets the jobs run. => { "larkmoor" => Quote, ... }
  def make_quotes(agency, application)
    Quoting::Quotes.request(agency.actor, application.id, Quoting::Quotes.prepare(agency.actor, application.id))
    run_outbox(agency)
    quotes_of(agency, application)
  end

  def quotes_of(agency, application) = Quoting::Quotes.for_application(agency.actor, application.id).index_by(&:carrier)

  def run_outbox(agency)
    perform_enqueued_jobs { 20.times { return if Access::Outbox.relay(agency.id).zero? } }
    flunk "the outbox hands over the same events again and again"
  end

  def confirm(agency, quote) = Policies::Confirmation.issue(agency.actor, quote)
  def bind(agency, quote, actor: agency.actor, confirmation: confirm(agency, quote)) = Policies::Bind.call(actor:, quote_id: quote.id, confirmation:)
  def agent_of(agency, scopes: Access::Actor::AGENT_SCOPES) = agency.actor.with(agent: agency.client_id, scopes:)
  def audit(agency, action) = within(agency) { Access::Audit.entries(action:) }

  def seconds
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    yield
    Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  end

  def assert_refused(code, &)
    error = assert_raises(Access::Refused, &)
    assert_equal code, error.code
    error
  end
end
