# frozen_string_literal: true

require "test_helper"

# Both ends of the alarms: the lines that the program writes, against the patterns that stand in Terraform.
class EventsTest < ActiveSupport::TestCase
  ALARMS = FilterPattern.of(Rails.root.join("../infra/terraform/modules/alarms/main.tf"))
  FIELDS = { "appetite.compared" => %w[event tenant decision carrier rulebook result], "switch.moved" => %w[event tenant carrier from to direction rulebook],
             "switch.position" => %w[event tenant carrier position rulebook proved] }.freeze

  setup do
    @agency = make_agency
    start_service
  end

  test "every alarm has a pattern here" do
    assert_equal %w[different failed switch-back switch-silent switch-unproved], ALARMS.keys.sort
  end

  test "a comparison: equal is quiet, another answer and no answer ring a bell each" do
    switch_to(@agency, :larkmoor, :service)
    said = [-> { }, -> { service.rules = StandIns::DECLINE }, -> { service.mode = :breaks }].map do |change|
      change.call
      lines { decide }.sole
    end
    assert_equal %w[equal different failed], said.map { |line| JSON.parse(line)["result"] }
    assert_equal [[], ["different"], ["failed"]], said.map { |line| bells(line) }
  end

  test "a silence under later rules rings as well, and an answer is not told, because it is not compared" do
    switch_to(@agency, :larkmoor, :service)
    later = write_change(2)
    service.rulebook = [rulebook, later]
    within(@agency) { Quoting::SwitchRow.where(carrier: "larkmoor").update_all(rulebook: later) }
    assert_empty lines { decide }
    service.mode = :breaks
    line = lines { decide }.sole
    assert_equal ["appetite.compared", "failed", later], JSON.parse(line).values_at("event", "result", "rulebook")
    assert_equal ["failed"], bells(line)
    assert_equal 0, within(@agency) { Quoting::Comparison.count }
  end

  test "a comparison in the shadow is written by the job" do
    switch_to(@agency, :larkmoor, :shadow)
    assert_empty lines { decide }
    line = lines { Quoting::CompareJob.new.send(:sweep, @agency.id) }.sole
    assert_equal({ "event" => "appetite.compared", "tenant" => @agency.id, "decision" => within(@agency) { Quoting::DecisionRow.sole.id }, "carrier" => "larkmoor",
                   "rulebook" => rulebook, "result" => "equal" }, JSON.parse(line))
  end

  test "a step back rings, a step forward does not, and neither is written before the outbox hands it over" do
    assert_empty lines { switch_to(@agency, :larkmoor, :canary) }
    Quoting::Switch.back!(operator(@agency), :larkmoor, from: "canary")
    moved = lines { run_outbox(@agency) }.sort_by { |line| JSON.parse(line).values_at("direction", "from") }
    assert_equal [%w[canary shadow back], %w[legacy shadow forward], %w[shadow canary forward]], moved.map { |line| JSON.parse(line).values_at("from", "to", "direction") }
    assert_equal [["switch-back"], [], []], moved.map { |line| bells(line) }
  end

  test "every carrier has a position, and one without a proof rings only where the service answers" do
    { fennimoor: :shadow, larkmoor: :canary, velloway: :service }.each { |carrier, state| switch_to(@agency, carrier, state) }
    assert_equal [["switch-silent"]], positions.values.uniq
    assert_equal Appetite::Fields::CARRIERS.map(&:to_s).sort, positions.keys.sort
    write_proof("prover.rb", "another prover")
    assert_equal %w[larkmoor velloway], positions.select { |_, names| names.include?("switch-unproved") }.keys.sort
  end

  test "a later rulebook is held against the proof of its own change" do
    switch_to(@agency, :larkmoor, :service)
    later = write_change(2)
    within(@agency) { Quoting::SwitchRow.where(carrier: "larkmoor").update_all(rulebook: later) }
    assert_equal ["switch-silent"], positions.fetch("larkmoor")
    FileUtils.rm(File.join(proof_root, "changes/#{later}.json"))
    assert_includes positions.fetch("larkmoor"), "switch-unproved"
  end

  test "what the database took back is not written" do
    switch_to(@agency, :larkmoor, :shadow)
    run_outbox(@agency)
    decision = decide
    compared = Quoting::Compared.new(legacy: decision.answer, service: decision.answer, failure: nil, took_ms: 1)
    written = lines do
      assert_raises(RuntimeError) { within(@agency) { compared.record(decision.id, "larkmoor", rulebook, "e" * 64) && raise("boom") } }
      assert_raises(RuntimeError) { within(@agency) { Quoting::Switch.back!(operator(@agency), :larkmoor, from: "shadow") && raise("boom") } }
      run_outbox(@agency)
    end
    assert_empty written
    assert_equal "shadow", Quoting::Switch.status(@agency.id, :larkmoor).state
  end

  test "a log that is broken stops no decision" do
    switch_to(@agency, :larkmoor, :service)
    Quoting::Events.out = File.open(File::NULL, "w").tap(&:close)
    assert_equal :accept, decide.answer.outcome
    assert_equal 1, within(@agency) { Quoting::Comparison.count }
  end

  test "it goes to standard output, one line at a time" do
    Quoting::Events.out = nil
    out, = capture_io { 2.times { Quoting::Events.write("switch.position", carrier: "larkmoor") } }
    assert_equal %({"event":"switch.position","carrier":"larkmoor"}\n) * 2, out
  end

  test "the queue knows the job, once a minute" do
    entry = Rails.application.config_for(:recurring, env: "production").fetch(:log_switch_positions)
    task = SolidQueue::RecurringTask.from_configuration("log_switch_positions", **entry)
    assert task.valid?, task.errors.full_messages.to_sentence
    assert_equal ["Quoting::LogPositionsJob", "* * * * *"], [task.class_name, Fugit.parse(task.schedule).to_cron_s]
  end

  private

  def decide = Quoting::Decisions.ensure(@agency.id, make_application(@agency).id, carriers: ["larkmoor"]).fetch("larkmoor")

  # What was written about this agency. No line may have a field that is not in the contract.
  def lines
    Quoting::Events.out = out = StringIO.new
    yield
    out.string.lines.select { |line| JSON.parse(line)["tenant"] == @agency.id }.each { |line| JSON.parse(line).then { |event| assert_equal FIELDS.fetch(event["event"]).sort, event.keys.sort } }
  end

  def bells(line) = ALARMS.select { |_, pattern| pattern.match?(line) }.keys
  # carrier => what its line sets off. `switch-silent` counts these lines, and rings when there are none.
  def positions = lines { Quoting::LogPositionsJob.perform_now }.to_h { |line| [JSON.parse(line)["carrier"], bells(line)] }
end
