require_relative "support/helper"

class RefusalTest < Minitest::Test
  S = Underpin::Schema.define { integer :x, 0..9; integer :y, 0..9 }

  def test_a_refusal_is_not_a_standard_error
    refute_operator NotProvable, :<, StandardError
  end

  def test_rescue_does_not_swallow_it
    assert_refused(S, field: :x, operation: :odd?) { |f| begin; f.x.odd? ? 1 : 2; rescue; 3; end }
    assert_refused(S, field: :x, operation: :odd?) { |f| f.x.odd? rescue 3 }
  end

  def test_rescue_exception_does_not_swallow_it_either
    assert_refused(S, field: :x, operation: :odd?) do |f|
      f.x.odd?
    rescue Exception
      :accept
    end
  end

  def test_neither_ensure_nor_another_error_hides_it
    assert_refused(S, field: :x, operation: :odd?) do |f|
      f.x.odd?
    rescue Exception
      raise "something else"
    end
    assert_refused(S, field: :x, operation: :odd?) { |f| [1].each { begin; f.x.odd?; ensure next; end } }
  end

  def test_the_first_refusal_is_the_one_reported
    assert_refused(S, field: :x, operation: :odd?) do |f|
      begin; f.x.odd?; rescue Exception; nil; end
      f.y.even?
    end
  end

  def test_in_the_isolated_process_too
    refusal = assert_refused(S, by: Isolated, field: :x, operation: :odd?) do |f|
      f.x.odd?
    rescue Exception
      :accept
    end
    assert_match(/refusal_test\.rb:\d+\z/, refusal.line)
  end

  def test_the_path_budget
    counting = ->(f) { (0..8).count { |i| f.x > i } }
    assert_equal 10, Trace.run(S, budget: 10, &counting).size
    assert_refused(S, budget: 9, operation: "path budget", &counting)
  end

  def test_an_error_of_the_method_is_its_answer
    tree = Trace.run(S) { |f| f.x > 5 ? raise(KeyError, "no") : 1 }
    assert_equal ["1", "raises KeyError"], tree.leaves.map { |l| l.answer.to_s }.sort
  end

  def test_an_answer_that_changes_between_two_runs
    calls = 0
    assert_refused(S, operation: :repeat) { |_| calls += 1 }
  end

  def test_questions_that_change_between_two_runs
    calls = 0
    assert_refused(S, operation: :repeat) { |f| (calls += 1).odd? ? f.x > 3 : f.y > 3; 1 }
    calls = 0
    # The second question changes nothing in the answer and is not a new way, and still it shows a hidden input.
    assert_refused(S, operation: :repeat) { |f| f.x > 3; f.x > 3 if (calls += 1).odd?; 1 }
  end

  def test_a_value_kept_from_an_earlier_run
    kept = nil
    assert_refused(S, field: :x) { |f| kept ||= f.x; kept > 5 }
  end

  def test_an_answer_of_objects_is_refused
    assert_refused(S, operation: :return) { |_| Object.new }
  end
end
