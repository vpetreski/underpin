# frozen_string_literal: true

require "test_helper"

class SwitchTest < ActiveSupport::TestCase
  setup do
    @agency = make_agency
    @operator = operator(@agency)
    start_service
    write_certificate
  end

  test "one step at a time, to the end and back again" do
    add_evidence(@agency, :larkmoor)
    assert_equal %w[shadow canary service], %w[legacy shadow canary].map { |from| forward(from).state }
    assert_refused(:at_the_end) { forward("service") }
    assert_equal %w[canary shadow legacy], %w[service canary shadow].map { |from| back(from).state }
    assert_refused(:at_the_start) { back("legacy") }
    assert_equal 6, audit(@agency, "switch.moved").size
  end

  test "only an operator moves it, forward and back, and every refusal is written down" do
    agent = @operator.with(agent: @agency.client_id)
    rosa = approver(@agency)
    { @agency.actor => :role_missing, rosa => :role_missing, agent => :agent_has_no_role }.each do |actor, code|
      assert_refused(code) { Quoting::Switch.forward!(actor, :larkmoor, from: "legacy") }
      assert_equal "legacy", state
    end
    forward("legacy")
    assert_refused(:role_missing) { Quoting::Switch.back!(rosa, :larkmoor, from: "shadow") }
    assert_refused(:bound_too_high) { forward("shadow") }
    Access::Sessions.sign_out(@operator)
    assert_refused(:session_ended) { back("shadow") }
    assert_equal "shadow", state
    seen = audit(@agency, "switch.move.refused")
    assert_equal %w[role_missing role_missing agent_has_no_role role_missing bound_too_high session_ended], seen.map { |entry| entry.dig("data", "code") }
    assert_equal [@agency.client_id], seen.filter_map { |entry| entry["act"] }
  end

  test "one wrong hash is no proof" do
    %i[prover schema legacy_source evaluator_source rulebook].each do |name|
      write_certificate(name => sha("prover.rb").reverse)
      assert_match "#{name}_changed", assert_refused(:proof_missing) { forward("legacy") }.message
    end
    write_certificate
    assert_equal "shadow", forward("legacy").state
  end

  test "the bytes are hashed when the switch is moved, not when the proof was written" do
    { "legacy.rb" => :legacy_source, "prover.rb" => :prover, "schema.rb" => :schema, "rulebook.json" => :rulebook }.each do |file, name|
      text = File.read(File.join(proof_root, file))
      write_proof(file, "#{text} ")
      assert_match "#{name}_changed", assert_refused(:proof_missing) { forward("legacy") }.message
      write_proof(file, text)
    end
    write_proof("legacy_helper.rb", "a helper that nobody traced")
    assert_match "legacy_source_changed", assert_refused(:proof_missing) { forward("legacy") }.message
  end

  test "no certificate, a broken one, and one that says not equal" do
    FileUtils.rm(File.join(proof_root, "certificate.json"))
    assert_refused(:proof_missing) { forward("legacy") }
    write_proof("certificate.json", "{")
    assert_refused(:proof_missing) { forward("legacy") }
    write_certificate(equal: false)
    assert_match "not_equal", assert_refused(:proof_missing) { forward("legacy") }.message
    write_certificate(equal: "true")
    assert_refused(:proof_missing) { forward("legacy") }
  end

  test "another evaluator is running than the one that was proved" do
    service.evaluator_source = "f" * 64
    assert_match "evaluator_source_changed", assert_refused(:proof_missing) { forward("legacy") }.message
  end

  test "an operator asks three times, and no answer is not called another evaluator" do
    calls = service.calls
    service.mode = :breaks
    assert_match(/3 times: answered 500/, assert_refused(:service_silent) { forward("legacy") }.message)
    assert_equal 3, service.calls - calls
    service.mode = ->(call) { call - calls < 6 ? :breaks : :well }
    assert_equal "shadow", forward("legacy").state
    write_proof("prover.rb", "another prover")
    service.mode = :breaks
    message = assert_refused(:proof_missing) { forward("shadow") }.message
    assert_match "prover_changed", message
    refute_match "evaluator_source_changed", message
  end

  test "a difference that was written a moment ago, in another agency too, stops the step" do
    other = make_agency
    add_evidence(@agency, :larkmoor, requests: 3_500)
    forward("legacy")
    assert_equal "canary", forward("shadow").state
    write_comparison(other, :larkmoor, "different")
    assert_equal 0, status.mismatches
    assert_refused(:bound_too_high) { forward("canary") }
    assert_equal 1, status.mismatches
  end

  test "a difference of a request that still holds the switch stops the step that waits for it" do
    add_evidence(@agency, :larkmoor, requests: 3_500)
    %w[legacy shadow].each { |from| forward(from) }
    written, go, pid = Array.new(3) { Queue.new }
    request = in_thread do
      within(@agency) do
        Quoting::SwitchRow.lock("for share").find_by!(carrier: "larkmoor")
        write_comparison(@agency, :larkmoor, "different")
        written << true
        go.pop
      end
    end
    written.pop
    step = in_thread do
      pid << ActiveRecord::Base.lease_connection.select_value("select pg_backend_pid()")
      forward("canary").state
    rescue Access::Refused => e
      e.code
    end
    waiting = pid.pop
    sleep 0.01 until Agency.owner.exec_params("select from pg_locks where not granted and pid = $1 and locktype in ('tuple', 'transactionid')", [waiting]).any?
    go << true
    request.value
    assert_equal :bound_too_high, step.value
  end

  test "from shadow on the traffic has to agree, at every step" do
    forward("legacy")
    assert_refused(:bound_too_high) { forward("shadow") }
    add_evidence(@agency, :larkmoor, requests: 5_000, mismatches: 3)
    assert_refused(:bound_too_high) { forward("shadow") }
    set_evidence(requests: 6_000, mismatches: 3)
    forward("shadow")
    set_evidence(requests: 6_001, mismatches: 4)
    assert_refused(:bound_too_high) { forward("canary") }
  end

  test "an outage locks the lever until a thousand answers in a row, and not for good" do
    add_evidence(@agency, :larkmoor)
    forward("legacy")
    3.times { count("failed") }
    assert_refused(:too_silent) { forward("shadow") }
    set_evidence(answered_in_a_row: 998)
    count("equal")
    assert_equal [999, false], status.then { |route| [route.answered_in_a_row, route.answers_in_time] }
    assert_match "last 999 requests", assert_refused(:too_silent) { forward("shadow") }.message
    count("equal")
    assert_equal [1_000, true, 0], status.then { |route| [route.answered_in_a_row, route.answers_in_time, route.mismatches] }
    assert_equal "canary", forward("shadow").state
    count("failed")
    assert_refused(:too_silent) { forward("canary") }
  end

  test "a different answer counts for ever, however many answers in a row follow and whatever is silent" do
    add_evidence(@agency, :larkmoor, requests: 3_500)
    forward("legacy")
    count("different")
    count("failed")
    set_evidence(answered_in_a_row: 3_501)
    assert_equal [1, false, true], status.then { |route| [route.mismatches, route.bound_holds, route.answers_in_time] }
    assert_refused(:bound_too_high) { forward("shadow") }
  end

  test "evidence for another rulebook or another carrier does not count" do
    forward("legacy")
    add_evidence(@agency, :fennimoor)
    within(@agency) { Quoting::ShadowTally.create!(carrier: "larkmoor", rulebook: SecureRandom.hex(32), evaluator_source: "e" * 64, requests: 100_000, answered_in_a_row: 100_000) }
    assert_refused(:bound_too_high) { forward("shadow") }
  end

  test "a new evaluator starts at zero, however good the old one was" do
    switch_to(@agency, :larkmoor, :canary)
    service.evaluator_source = "f" * 64
    write_certificate(evaluator_source: "f" * 64)
    assert_refused(:bound_too_high) { forward("canary") }
    add_evidence(@agency, :larkmoor, evaluator_source: "f" * 64)
    assert_equal "service", forward("canary").state
  end

  test "back needs no proof, no evidence and no service" do
    switch_to(@agency, :larkmoor, :canary)
    FileUtils.rm(File.join(proof_root, "certificate.json"))
    service.mode = :hangs
    set_evidence(requests: 10, mismatches: 10, answered_in_a_row: 0)
    assert_equal "shadow", back("canary").state
  end

  test "two operators who press at once move one step" do
    results = 2.times.map do
      Thread.new do
        forward("legacy").state
      rescue Access::Refused => e
        e.code
      ensure
        ActiveRecord::Base.connection_handler.clear_active_connections!
      end
    end.map(&:value)
    assert_equal ["moved_meanwhile", "shadow"], results.map(&:to_s).sort
    assert_equal "shadow", state
  end

  test "each agency and each carrier has a switch of its own" do
    other = make_agency
    forward("legacy")
    assert_equal %w[legacy legacy], [Quoting::Switch.status(other.id, :larkmoor).state, Quoting::Switch.status(@agency.id, :velloway).state]
    assert_refused(:carrier_unknown) { Quoting::Switch.forward!(@operator, "nobody", from: "legacy") }
  end

  private

  def forward(from) = Quoting::Switch.forward!(@operator, :larkmoor, from:)
  def back(from) = Quoting::Switch.back!(@operator, :larkmoor, from:)
  def status = Quoting::Switch.status(@agency.id, :larkmoor)
  def state = status.state

  def count(result)
    write_comparison(@agency, :larkmoor, result)
    Quoting::Counting.call
  end

  def in_thread
    Thread.new do
      yield
    ensure
      ActiveRecord::Base.connection_handler.clear_active_connections!
    end
  end

  def set_evidence(counts) = within(@agency) { Quoting::ShadowTally.where(carrier: "larkmoor", rulebook:).update_all(counts) }
end
