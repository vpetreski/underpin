# frozen_string_literal: true

require "test_helper"

# The service answers for real now, and then it does not.
class DeadServiceTest < ActiveSupport::TestCase
  setup do
    @agency = make_agency
    start_service.rules = ->(_facts) { { outcome: :refer, field: nil, reason: :from_the_service } }
  end

  test "in service the service answers, and the legacy code stands in when it is gone" do
    switch_to(@agency, :larkmoor, :service)
    assert_equal :from_the_service, decide.fetch("larkmoor").answer.reason
    before = tally
    %i[breaks hangs babbles].each { |mode| (service.mode = mode) && assert_equal(:within_appetite, decide.fetch("larkmoor").answer.reason) }
    service.stop
    assert_equal :within_appetite, decide.fetch("larkmoor").answer.reason
    assert_equal({ **before, answered_in_a_row: 0 }, tally, "four silences are not four wrong answers")
  end

  test "a service that sends one byte after the other does not get more time than one that is silent" do
    switch_to(@agency, :larkmoor, :service)
    service.mode = :drips
    took = seconds { assert_equal :within_appetite, decide.fetch("larkmoor").answer.reason }
    assert_operator took, :<, 1.5
    assert_equal "Timeout::Error", within(@agency) { Quoting::Comparison.order(:id).last.failure }
  end

  test "an evaluator that was not proved is not believed in service either, and the stand-in answer carries the old rulebook" do
    switch_to(@agency, :larkmoor, :service)
    before = tally
    service.evaluator_source = "f" * 64
    decision = decide.fetch("larkmoor")
    assert_equal [:within_appetite, Quoting::Rulebook.legacy_id], [decision.answer.reason, decision.rulebook]
    assert_equal({ **before, answered_in_a_row: 0 }, tally)
  end

  test "six carriers wait for a hanging service once, not six times" do
    Appetite::Fields::CARRIERS.each { |carrier| switch_to(@agency, carrier, :service) }
    service.mode = :hangs
    application = make_application(@agency)
    took = seconds { assert_equal 6, decide(application, Appetite::Fields::CARRIERS).size }
    assert_operator took, :<, 1.2
  end

  test "no transaction is open while the service is asked" do
    switch_to(@agency, :larkmoor, :service)
    client = Quoting::Engines.service
    assert_raises(Access::Tenancy::StillOpen) { within(@agency) { client.decide(rulebook:, facts: {}) } }
  end

  test "in the canary a tenth asks the service, always the same applications, and the legacy answer wins a disagreement" do
    switch_to(@agency, :larkmoor, :canary)
    before = service.calls
    applications = 40.times.map { make_application(@agency) }
    answers = applications.map { |application| decide(application).fetch("larkmoor").answer.reason }
    chosen = applications.count { |application| Quoting::Decisions.send(:canary?, application.id) }
    assert_equal [:within_appetite], answers.uniq
    assert_equal chosen, service.calls - before
    assert_equal 40 - chosen, within(@agency) { Quoting::DecisionRow.where(comparison: "waiting").count }
    assert_includes 5..15, (1..10_000).count { |id| Quoting::Decisions.send(:canary?, id) } / 100
  end

  test "in the canary the service answers where both agree, and its reason is the one that is kept" do
    switch_to(@agency, :larkmoor, :canary)
    service.rules = ->(_facts) { { outcome: :accept, field: nil, reason: :from_the_service } }
    applications = 40.times.map { make_application(@agency) }
    asked = applications.select { |application| Quoting::Decisions.send(:canary?, application.id) }
    answers = applications.to_h { |application| [application, decide(application).fetch("larkmoor").answer.reason] }
    assert_equal asked, answers.select { |_, reason| reason == :from_the_service }.keys
    assert_equal [:within_appetite], answers.except(*asked).values.uniq
  end

  test "a silence in the canary stops the asking for that application, and the job asks for the others later" do
    Appetite::Fields::CARRIERS.each { |carrier| switch_to(@agency, carrier, :canary) }
    service.mode = :breaks
    application = make_application(@agency)
    application = make_application(@agency) until Quoting::Decisions.send(:canary?, application.id)
    before = service.calls
    decide(application, Appetite::Fields::CARRIERS)
    assert_equal 1, service.calls - before
    assert_equal({ "done" => 1, "waiting" => 5 }, within(@agency) { Quoting::DecisionRow.group(:comparison).count })
    Quoting::CompareJob.new.send(:sweep, @agency.id)
    Quoting::Counting.call
    assert_equal [0], within(@agency) { Quoting::ShadowTally.where(rulebook:).pluck(:answered_in_a_row).uniq }
  end

  test "a policy that would start in the past needs a new date first" do
    application = make_application(@agency, effective_on: 3.days.from_now.to_date.iso8601)
    travel(4.days) { assert_refused(:effective_date_passed) { decide(application) } }
  end

  private

  def decide(application = make_application(@agency), carriers = ["larkmoor"]) = Quoting::Decisions.ensure(@agency.id, application.id, carriers:)
  def tally = counted(@agency)
end
