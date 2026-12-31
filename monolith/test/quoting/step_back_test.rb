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

  private

  def decide(application) = Quoting::Decisions.ensure(@agency.id, application.id, carriers: ["larkmoor"]).fetch("larkmoor").answer.then { |answer| [answer.outcome, answer.reason] }

  def step_back
    Quoting::Switch.back!(operator(@agency), :larkmoor, from: Quoting::Switch.status(@agency.id, :larkmoor).state)
  end
end
