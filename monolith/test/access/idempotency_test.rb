# frozen_string_literal: true

require "test_helper"

class IdempotencyTest < ActiveSupport::TestCase
  setup { @agency = make_agency }

  test "the same key does the work once and gives the same answer" do
    runs = 0
    first, second = 2.times.map { run_once { [201, { run: runs += 1 }] } }
    assert_equal [1, 201, first.body], [runs, second.status, second.body]
    assert_equal [false, true], [first.replayed, second.replayed]
  end

  test "two at once with the same key: the second waits and gets the answer of the first" do
    runs = Queue.new
    answers = 2.times.map do
      Thread.new do
        run_once { runs << 1; sleep 0.2; [201, { number: SecureRandom.hex }] }
      ensure
        ActiveRecord::Base.connection_handler.clear_active_connections!
      end
    end.map(&:value)
    assert_equal 1, runs.size
    assert_equal 1, answers.map(&:body).uniq.size
  end

  test "the same key for something else is refused" do
    run_once { [201, {}] }
    assert_refused(:idempotency_key_reused) { run_once(fingerprint: "other") { flunk } }
  end

  test "work that failed can be tried again with the same key" do
    assert_raises(RuntimeError) { run_once { raise "crash" } }
    assert_equal 201, run_once { [201, {}] }.status
  end

  private

  def run_once(fingerprint: "same", &) = Access::Idempotency.run(@agency.actor, key: "key-12345678", fingerprint:, &)
end
