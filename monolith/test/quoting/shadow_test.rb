# frozen_string_literal: true

require "test_helper"

class ShadowTest < ActiveSupport::TestCase
  setup do
    @agency = make_agency
    start_service
    switch_to(@agency, :larkmoor, :shadow)
    @before = service.calls
  end

  test "the user's request asks nobody; the comparison happens later" do
    decide
    assert_equal [@before, 0], [service.calls, tally[:requests]]
    compare
    assert_equal [@before + 1, { requests: 1, mismatches: 0, answered_in_a_row: 1 }], [service.calls, tally]
    compare
    assert_equal 1, tally[:requests]
  end

  test "a dead or a hanging service neither slows nor changes the answer; each time the count of answers in a row starts again" do
    %i[hangs breaks babbles].each do |mode|
      service.mode = :well
      decide
      compare
      assert_equal 1, tally[:answered_in_a_row]
      service.mode = mode
      took = seconds { assert_equal :accept, decide.outcome }
      assert_operator took, :<, 0.4
      compare
      assert_equal 0, tally[:answered_in_a_row]
    end
    assert_equal({ requests: 3, mismatches: 0, answered_in_a_row: 0 }, tally)
    silent = comparisons.reject { |row| row.failure.nil? }
    assert_equal ["Net::ReadTimeout", "answered 500", "not JSON"], silent.map(&:failure)
    assert_operator silent.first.took_ms, :>=, 450, "it waited half a second and says so"
  end

  test "a different answer is an answer" do
    service.rules = StandIns::DECLINE
    decide
    compare
    assert_equal({ requests: 1, mismatches: 1, answered_in_a_row: 1 }, tally)
  end

  test "counts that arrive together are all counted" do
    key = { carrier: "larkmoor", rulebook:, evaluator_source: "e" * 64 }
    count = lambda do |results|
      results.map do |result|
        Thread.new do
          10.times { within(@agency) { Quoting::ShadowTally.count!(**key, result:) } }
        ensure
          ActiveRecord::Base.connection_handler.clear_active_connections!
        end
      end.each(&:join)
    end
    count.(%w[equal different failed equal])
    assert_equal [30, 10], tally.values_at(:requests, :mismatches)
    within(@agency) { Quoting::ShadowTally.count!(**key, result: "failed") }
    count.(%w[equal equal equal])
    assert_equal({ requests: 60, mismatches: 10, answered_in_a_row: 30 }, tally)
  end

  test "another outcome is a mismatch, another reason is only a note" do
    service.rules = StandIns::DECLINE
    decide
    compare
    service.rules = ->(_facts) { { outcome: :accept, field: nil, reason: :other_words } }
    decide
    compare
    assert_equal [["different", true], ["equal", true]], comparisons.map { |row| [row.result, row.reason_differs] }
    assert_equal({ requests: 2, mismatches: 1, answered_in_a_row: 2 }, tally)
  end

  test "another question is another answer" do
    Quoting::Engines.legacy = ->(_facts) { { outcome: :needs_answer, field: :revenue, reason: :answer_missing } }
    service.rules = ->(_facts) { { outcome: :needs_answer, field: :payroll, reason: :answer_missing } }
    decide
    compare
    assert_equal({ requests: 1, mismatches: 1, answered_in_a_row: 1 }, tally)
  end

  test "an answer of another evaluator or another rulebook is no answer" do
    service.evaluator_source = "f" * 64
    decide
    compare
    service.rulebook = "0" * 64
    decide
    compare
    assert_equal ["another evaluator answered", "answered 409"], comparisons.map(&:failure)
  end

  test "it compares the applicant as it was decided, not as it is now" do
    application = make_application(@agency, revenue: 111)
    decide(application)
    Intake::Applications.change(@agency.actor, application.id, revenue: 222)
    seen = []
    service.rules = ->(facts) { seen << facts[:revenue]; { outcome: :accept, field: nil, reason: :x } }
    compare
    assert_equal [111], seen
  end

  test "two workers count one comparison once, and a dead worker's claim is taken over" do
    decide
    within(@agency) { Quoting::DecisionRow.where(comparison: "waiting").update_all(claimed_at: Time.current) }
    compare
    assert_equal 0, tally[:requests]
    travel(61.seconds) { compare }
    assert_equal 1, tally[:requests]
  end

  test "the counts of all agencies are one evidence" do
    other = make_agency
    switch_to(other, :larkmoor, :shadow)
    [@agency, other].each { |agency| Quoting::Decisions.ensure(agency.id, make_application(agency).id, carriers: ["larkmoor"]) }
    compare
    assert_equal 2, tally[:requests]
  end

  private

  def decide(application = make_application(@agency)) = Quoting::Decisions.ensure(@agency.id, application.id, carriers: ["larkmoor"]).fetch("larkmoor").answer
  def tally = within(@agency) { Quoting::ShadowTally.read(carrier: "larkmoor", rulebook:, evaluator_source: "e" * 64) }
  def comparisons = within(@agency) { Quoting::Comparison.order(:id).to_a }

  # Only the agencies of this test: other workers have decisions of their own in the same database.
  def compare
    job = Quoting::CompareJob.new
    ids = Agency.owner.exec("select id from tenants").field_values("id").map(&:to_i)
    mine = ids.select { |id| Access::Tenancy.within(id) { Quoting::SwitchRow.exists?(rulebook:) } }
    mine.each { |id| job.send(:sweep, id) }
  end
end
