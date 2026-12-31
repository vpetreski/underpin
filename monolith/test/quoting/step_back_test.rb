# frozen_string_literal: true

require "test_helper"

# What a step back does to applications under way: contract, "Switch".
class StepBackTest < ActiveSupport::TestCase
  setup do
    @agency = make_agency
    start_service.rules = ->(_facts) { { outcome: :refer, field: nil, reason: :from_the_service } }
    switch_to(@agency, :larkmoor, :service)
  end

  test "without a quote it is decided again by the legacy code, wherever the switch now stands" do
    application = make_application(@agency)
    assert_equal [:refer, :from_the_service], decide(application)
    step_back
    calls = service.calls
    run_outbox(@agency)
    assert_equal [:accept, :within_appetite], decide(application)
    assert_equal calls, service.calls, "the service was asked although the legacy code has to decide"
    assert_equal ["step_back", nil], within(@agency) { Quoting::DecisionRow.where(application_id: application.id, carrier: "larkmoor").order(:id).pluck(:superseded_by) }
  end

  test "it is right before the job has run as well" do
    application = make_application(@agency)
    decide(application)
    step_back
    assert_equal [:accept, :within_appetite], decide(application)
  end

  test "whoever asks for quotes while the switch steps back is told the answer that stands" do
    service.rules = StandIns::DECLINE
    application = make_application(@agency)
    before = Quoting::Quotes.prepare(@agency.actor, application.id)
    step_back
    line = Quoting::Quotes.request(@agency.actor, application.id, before).find { |one| one.carrier == "larkmoor" }
    assert_equal [:accept, :within_appetite, "waiting"], [line.outcome, line.reason, line.request]
    assert_equal "accept", audit(@agency, "quotes.requested").last.dig("data", "lines").find { |one| one["carrier"] == "larkmoor" }["outcome"]
  end

  # Somebody holds one of the decisions for longer than a statement may take otherwise.
  test "a step back is not given up because it takes long" do
    application = make_application(@agency)
    decide(application)
    held = Queue.new
    holder = Thread.new do
      within(@agency) { Quoting::DecisionRow.lock.where(application_id: application.id).load && held << true && sleep(0.6) }
    ensure
      ActiveRecord::Base.connection_handler.clear_active_connections!
    end
    held.pop
    ActiveRecord::Base.lease_connection.execute("set statement_timeout = 300")
    step_back
    assert_equal "300ms", ActiveRecord::Base.lease_connection.select_value("show statement_timeout")
    assert_equal ["step_back"], within(@agency) { Quoting::DecisionRow.pluck(:superseded_by) }
  ensure
    ActiveRecord::Base.lease_connection.execute("set statement_timeout = 5000")
    holder&.value
  end

  test "an issued quote keeps its answer and its rulebook, and can be bound" do
    service.rules = StandIns::ACCEPT
    application = make_application(@agency)
    quote = make_quotes(@agency, application).fetch("larkmoor")
    Quoting::Engines.legacy = StandIns::DECLINE
    step_back
    run_outbox(@agency)
    assert_equal quote, quotes_of(@agency, application).fetch("larkmoor")
    assert_equal [:accept, :within_appetite], decide(application)
    assert_equal "bound", bind(@agency, quote).status
  end

  test "a changed effective date is always a new decision, with or without a quote, before and after the step back" do
    service.rules = StandIns::ACCEPT
    application = make_application(@agency)
    quote = make_quotes(@agency, application).fetch("larkmoor")
    service.rules = ->(facts) { { outcome: :refer, field: nil, reason: :"day_#{facts[:effective_on]}" } }
    change = ->(days) { Intake::Applications.change(@agency.actor, application.id, effective_on: days.days.from_now.to_date.iso8601) }
    change.(40)
    assert_equal [:refer, :"day_#{40.days.from_now.to_date.jd}"], decide(application)
    assert_refused(:quote_outdated) { bind(@agency, quote) }
    2.times { step_back }
    change.(50)
    assert_equal [:accept, :within_appetite], decide(application)
  end

  test "a quote that is on its way during the step back stands on the new decision" do
    application = make_application(@agency)
    service.rules = StandIns::ACCEPT
    stepped = false
    slow = lambda do |asked|
      step_back unless stepped
      stepped = true
      [Quoting::SimulatedCarriers.answer(asked, 100)]
    end
    Quoting::Engines.carriers = Quoting::SimulatedCarriers::ALL.merge("larkmoor" => slow)
    Quoting::Engines.legacy = ->(_facts) { { outcome: :accept, field: nil, reason: :legacy_said_so } }
    assert_equal "legacy_said_so", make_quotes(@agency, application).fetch("larkmoor").reason
  end

  test "the legacy code says no: the carrier's late price becomes no quote" do
    application = make_application(@agency)
    service.rules = StandIns::ACCEPT
    Quoting::Engines.legacy = StandIns::DECLINE
    Quoting::Engines.carriers = Quoting::SimulatedCarriers::ALL.merge("larkmoor" => lambda { |asked|
      step_back
      [Quoting::SimulatedCarriers.answer(asked, 100)]
    })
    refute make_quotes(@agency, application).key?("larkmoor")
    assert_equal ["withdrawn"], within(@agency) { Quoting::QuoteRequest.where(carrier: "larkmoor").pluck(:status) }
  end

  test "an answer of the service that arrives after the step back is thrown away" do
    application = make_application(@agency)
    asked = Queue.new
    go_on = Queue.new
    service.rules = ->(_facts) { asked << 1; go_on.pop; { outcome: :refer, field: nil, reason: :too_late } }
    Quoting::Engines.service = Quoting::AppetiteClient.new(service.url, read_timeout: 5)
    deciding = Thread.new do
      decide(application)
    ensure
      ActiveRecord::Base.connection_handler.clear_active_connections!
    end
    asked.pop
    step_back
    2.times { go_on << 1 } # one for the late answer, one in case the canary asks once more
    assert_equal [:accept, :within_appetite], deciding.value
    assert_equal ["within_appetite"], within(@agency) { Quoting::DecisionRow.where(application_id: application.id).pluck(:reason) }
  end

  test "the lever moves at every try: the last one is decided while the lever waits, and nobody is turned away" do
    application = make_application(@agency)
    asked = 0
    another = nil
    waited = nil
    Quoting::Engines.legacy = lambda do |_facts|
      asked += 1
      if asked <= Quoting::Decisions::TRIES
        step_back
      else
        another = Thread.new do
          Quoting::Switch.forward!(operator(@agency), :larkmoor, from: "legacy").state
        ensure
          ActiveRecord::Base.connection_handler.clear_active_connections!
        end
        waited = another.join(1).nil?
      end
      { outcome: :accept, field: nil, reason: :within_appetite }
    end
    assert_equal [:accept, :within_appetite], decide(application)
    assert waited, "the switch moved while the last try was under way"
    assert_equal "shadow", another.value
    assert_equal Quoting::Decisions::TRIES + 1, asked
  end

  test "only what is still open is taken back: not what was bound, changed since, or can no longer start" do
    service.rules = StandIns::ACCEPT
    waiting, bound, changed = 3.times.map { make_application(@agency).tap { |application| decide(application) } }
    within(@agency) { Intake::Applications.close(bound.id) }
    Intake::Applications.change(@agency.actor, changed.id, revenue: 1)
    assert_equal [waiting.id], still_open
    travel(30.days) { assert_equal [waiting.id], still_open, "it can start today" }
    travel(31.days) { assert_empty still_open }
    step_back
    assert_equal [waiting.id], within(@agency) { Quoting::DecisionRow.where(superseded_by: "step_back").pluck(:application_id) }
  end

  test "however many old decisions there are, a step back reads and changes the same few rows" do
    3.times { decide(make_application(@agency)) }
    few = plans
    Agency.owner.transaction do |owner|
      owner.exec_params("select set_config('app.tenant', $1, true)", [@agency.id.to_s])
      owner.exec("insert into applications (tenant_id, business_name, line, state, class_code, kind, effective_on, created_at, updated_at)
                  select tenant_id, 'Old', line, state, class_code, kind, current_date - 1 - n % 1000, now(), now() from (select * from applications order by id limit 1) a, generate_series(1, 20000) n")
      owner.exec("insert into decisions (tenant_id, application_id, application_version, carrier, outcome, reason, rulebook, applicant, effective_on, superseded_at, superseded_by, created_at)
                  select a.tenant_id, a.id, 1, 'larkmoor', 'decline', 'old', 'old', '{}', a.effective_on, case when a.id % 2 = 0 then now() end, case when a.id % 2 = 0 then 'step_back' end, now()
                  from applications a where a.business_name = 'Old'")
    end
    %w[applications decisions].each { |table| Agency.owner.exec("analyze #{table}") }
    many = plans
    assert_equal [%w[index_decisions_open], %w[index_decisions_stepped_back]], many.map { |plan| plan[:indexes].grep(/index_decisions_(open|stepped_back)/) }
    assert_equal few.map { |plan| plan[:rows] }, many.map { |plan| plan[:rows] }
    assert_operator many.sum { |plan| plan[:pages] }, :<, 60, "it reads pages of old rows"
    step_back
    assert_equal 3, within(@agency) { Quoting::DecisionRow.can_still_start.where(superseded_by: "step_back").count }
  end

  test "a price that waits for a decision which nobody can give any more is withdrawn" do
    service.rules = StandIns::ACCEPT
    application = make_application(@agency)
    Quoting::Quotes.request(@agency.actor, application.id, Quoting::Quotes.prepare(@agency.actor, application.id))
    step_back
    travel(31.days) do
      request = within(@agency) { Quoting::QuoteRequest.find_by!(application_id: application.id, carrier: "larkmoor") }
      Quoting::AskCarrierJob.perform_now(@agency.id, { "quote_request_id" => request.id })
      assert_equal "withdrawn", within(@agency) { request.reload.status }
    end
  end

  private

  def still_open = within(@agency) { Quoting::DecisionRow.still_open.where(carrier: "larkmoor").pluck(:application_id).sort }

  # What PostgreSQL does for the two queries of a step back: the rows that come out, the pages it touches, the indexes it takes.
  def plans
    queries = [Quoting::DecisionRow.still_open.where(carrier: "larkmoor"), Quoting::DecisionRow.can_still_start.where(carrier: "larkmoor", superseded_by: "step_back")]
    within(@agency) do
      queries.map do |query|
        plan = JSON.parse(Quoting::DecisionRow.lease_connection.select_value("explain (analyze, buffers, format json) #{query.to_sql}")).first.fetch("Plan")
        { rows: plan["Actual Rows"].to_i, pages: plan["Shared Hit Blocks"] + plan["Shared Read Blocks"], indexes: indexes(plan) }
      end
    end
  end

  def indexes(plan) = [plan["Index Name"], *plan.fetch("Plans", []).flat_map { |part| indexes(part) }].compact

  def decide(application) = Quoting::Decisions.ensure(@agency.id, application.id, carriers: ["larkmoor"]).fetch("larkmoor").answer.then { |answer| [answer.outcome, answer.reason] }

  def step_back
    Quoting::Switch.back!(operator(@agency), :larkmoor, from: Quoting::Switch.status(@agency.id, :larkmoor).state)
  end
end
