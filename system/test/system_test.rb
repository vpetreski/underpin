# frozen_string_literal: true

require "json"
require "minitest/autorun"
require "open3"
require_relative "../client"
require_relative "../applicants"

class SystemTest < Minitest::Test
  # A server that stops for half a second must show in every request that was due meanwhile, also in those that nobody could send.
  def test_a_pause_of_the_server_is_seen_by_everybody_who_waited
    load = Load.new(workers: 1)
    log = Log.new
    load.start(20) do |number, due|
      sleep 0.5 if number == 5
      log.add(due:, kind: :read, seconds: Load.now - due, failure: nil)
    end
    sleep 1.2
    load.finish

    waited = log.all.count { |request| request.seconds > 0.1 }
    assert_operator waited, :>=, 7, "a closed loop would show one"
    assert_operator log.all.size, :>=, 20
  end

  def test_steps_come_in_the_order_of_their_moments
    load = Load.new(workers: 1)
    seen = Queue.new
    now = Load.now
    [0.3, 0.1, 0.2].each { |later| load.at(now + later) { seen << later } }
    load.finish

    assert_equal [0.1, 0.2, 0.3], Array.new(3) { seen.pop }
  end

  def test_a_mistake_in_a_step_does_not_pass_silently
    load = Load.new(workers: 1)
    load.at(Load.now) { raise ArgumentError, "mine" }

    assert_equal "mine", assert_raises(ArgumentError) { load.finish }.message
  end

  def test_percentiles
    times = (1..200).map { |ms| ms / 1_000.0 }

    assert_equal [100.0, 190.0, 198.0, 200.0], [50, 95, 99, 100].map { |percent| Log.percentile(times, percent) }
    assert_equal 7.0, Log.percentile([0.007], 99)
    assert_nil Log.percentile([], 50)
  end

  def test_nobody_answers_is_a_failure_and_not_an_exception
    log = Log.new
    answer = Client.new(log).ask(:read, :Get, "/")

    assert_nil answer.status
    assert_equal [1, 1], [log.all.size, log.failures.size]
  end

  # Applicants that the rules cannot take would be refused at the door and measure nothing.
  def test_applicants_are_possible_and_of_all_kinds
    applicants = Applicants.new(1)
    outcomes = (0...600).flat_map do |number|
      Rules::CARRIERS.map { |carrier| Rules.answer(Rules::FIRST, { **applicants[number], carrier:, quoted_on: applicants.today }).first }
    end.tally

    assert_equal %w[accept decline needs_answer not_offered refer], outcomes.keys.sort
    assert_operator outcomes["accept"], :>, 300
    assert_equal applicants[7], applicants[7]
  end

  def test_the_record_changes_only_the_keys_it_was_given
    old = { "a" => { "pass" => true, "command" => "x", "at" => "then" }, "b" => { "pass" => true } }
    output, status = Open3.capture2("ruby", File.expand_path("../record.rb", __dir__), "./underpin", "test", stdin_data: "#{JSON.generate(old)}\n---\n{\"b\":{\"pass\":false,\"n\":2}}")
    new = JSON.parse(output)

    assert status.success?
    assert_equal old["a"], new["a"]
    assert_equal [false, "./underpin test", 2], new["b"].values_at("pass", "command", "n")
  end
end
