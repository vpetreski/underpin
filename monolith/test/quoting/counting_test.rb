# frozen_string_literal: true

require "test_helper"

# Who counts, when, and in which order. All tests here share one database with other processes, so each has a rulebook of its own.
class CountingTest < ActiveSupport::TestCase
  setup do
    @agency = make_agency
    start_service
  end

  test "a request that has compared and not ended yet holds up nobody" do
    switch_to(@agency, :larkmoor, :service)
    applications = Array.new(8) { make_application(@agency) }
    write_comparison(@agency, :larkmoor, "equal")
    within(@agency) do
      write_comparison(@agency, :larkmoor, "equal")
      took = seconds { assert_equal 8, in_threads(applications) { |one| Quoting::Decisions.ensure(@agency.id, one.id, carriers: ["larkmoor"]) }.size }
      assert_operator took, :<, 1.5
    end
    assert_equal 5_010, counted(@agency)[:requests]
  end

  test "a request changes no count" do
    nobody_counts do
      write_comparison(@agency, :larkmoor, "equal")
      refute(within(@agency) { Quoting::ShadowTally.exists?(rulebook:) })
    end
    assert_equal 1, counted(@agency)[:requests]
  end

  # Both are stopped at the count itself, when they have read what is to be counted.
  test "two who count at the same time count once" do
    write_comparison(@agency, :larkmoor, "equal")
    counted(@agency)
    4.times { write_comparison(@agency, :larkmoor, "equal") }
    pids = Queue.new
    counters = Agency.owner.transaction do |owner|
      owner.exec_params("select from shadow_tallies where rulebook = $1 for update", [rulebook])
      started = Array.new(2) { thread { pids << backend; Quoting::Counting.call } }
      both = "{#{Array.new(2) { pids.pop }.join(",")}}"
      sleep 0.01 until owner.exec_params("select count(distinct pid) from pg_locks where not granted and pid = any($1::int[])", [both])[0]["count"] == "2"
      started
    end
    counters.each(&:value)
    assert_equal({ requests: 5, mismatches: 0, answered_in_a_row: 5 }, counted(@agency))
  end

  test "a job that is not the one who counts does not wait, a step of the switch does" do
    counter = nil
    nobody_counts do
      write_comparison(@agency, :larkmoor, "equal")
      assert_operator seconds { thread { Quoting::CountJob.new.perform }.value }, :<, 1
      refute(within(@agency) { Quoting::ShadowTally.exists?(rulebook:) })
      counter = thread { Quoting::Counting.of(@agency.id) }
      assert_nil counter.join(0.3)
    end
    counter.value
    assert_equal 1, within(@agency) { Quoting::ShadowTally.find_by!(rulebook:).requests }
  end

  test "the row of answers starts again after the last silence of a batch, and a difference stays" do
    %w[equal failed equal different failed equal equal].each { |result| write_comparison(@agency, :larkmoor, result) }
    assert_equal({ requests: 5, mismatches: 1, answered_in_a_row: 2 }, counted(@agency))
    write_comparison(@agency, :larkmoor, "equal")
    assert_equal({ requests: 6, mismatches: 1, answered_in_a_row: 3 }, counted(@agency))
    write_comparison(@agency, :larkmoor, "failed")
    assert_equal({ requests: 6, mismatches: 1, answered_in_a_row: 0 }, counted(@agency))
  end

  test "the order is that of the comparisons, not that of the agencies" do
    other = make_agency
    write_comparison(other, :larkmoor, "equal")
    write_comparison(@agency, :larkmoor, "failed")
    write_comparison(other, :larkmoor, "equal")
    assert_equal({ requests: 2, mismatches: 0, answered_in_a_row: 1 }, counted(@agency))
  end

  test "a comparison whose transaction ends late is counted, and an answer from before a silence is not in the row after it" do
    write_comparison(@agency, :larkmoor, "equal")
    written, go = Queue.new, Queue.new
    late = thread do
      within(@agency) do
        write_comparison(@agency, :larkmoor, "different")
        written << true
        go.pop
      end
    end
    written.pop
    %w[failed equal].each { |result| write_comparison(@agency, :larkmoor, result) }
    assert_equal({ requests: 2, mismatches: 0, answered_in_a_row: 1 }, counted(@agency))
    go << true
    late.value
    assert_equal({ requests: 3, mismatches: 1, answered_in_a_row: 1 }, counted(@agency))
  end

  test "more than one batch is counted in one go" do
    write_comparison(@agency, :larkmoor, "equal")
    within(@agency) do
      Quoting::Comparison.connection.execute("insert into comparisons (tenant_id, decision_id, carrier, rulebook, evaluator_source, result, legacy, took_ms, created_at)
        select tenant_id, decision_id, carrier, rulebook, evaluator_source, result, legacy, took_ms, created_at from comparisons, generate_series(1, 2100)")
    end
    assert_equal({ requests: 2_101, mismatches: 0, answered_in_a_row: 2_101 }, counted(@agency))
    assert_equal 0, within(@agency) { Quoting::Comparison.where(counted_at: nil).count }
  end

  private

  # A test beside this one counts for all agencies, so also for ours. While we hold the lock of the count, nobody does.
  def nobody_counts
    Agency.owner.transaction do |owner|
      owner.exec("select pg_advisory_xact_lock(#{Quoting::Counting::LINE})")
      yield
    end
  end

  def backend = ActiveRecord::Base.lease_connection.select_value("select pg_backend_pid()")
  def in_threads(list) = list.map { |one| thread { yield one } }.map(&:value)

  def thread
    Thread.new do
      yield
    ensure
      ActiveRecord::Base.connection_handler.clear_active_connections!
    end
  end
end
