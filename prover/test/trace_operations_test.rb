require_relative "support/helper"

# The supported operations on an integer field, one test each. Every value of the field is compared with the real method.
class TraceOperationsTest < Minitest::Test
  VALUES = (-25..25).to_a

  def right(&) = assert_traced_right(schema { integer :x, -25..25 }, { x: VALUES }, &)

  def test_less = right { |f| f.x < 5 }
  def test_less_or_equal = right { |f| f.x <= 5 }
  def test_greater = right { |f| f.x > 5 }
  def test_greater_or_equal = right { |f| f.x >= 5 }
  def test_equal = right { |f| f.x == 5 }
  def test_not_equal = right { |f| f.x != 5 }
  def test_case_equal = right { |f| f.x === 5 }
  def test_three_way = right { |f| f.x <=> 5 }
  def test_equal_to_something_that_is_no_number = right { |f| [f.x == nil, f.x == :a, f.x == "5", f.x != nil, f.x == true] }
  def test_constant_on_the_left = right { |f| [5 < f.x, 5 <= f.x, 5 > f.x, 5 >= f.x, 5 == f.x, 5 != f.x, 5 <=> f.x] }
  def test_between = right { |f| f.x.between?(-3, 7) }
  def test_between_with_the_field_as_a_limit = right { |f| 5.between?(f.x, 9) }
  def test_clamp_of_a_constant = right { |f| f.x < 9 && 5.clamp(f.x, 9) == 5 }
  def test_range_cover = right { |f| (-3..7).cover?(f.x) }
  def test_range_include = right { |f| (-3...7).include?(f.x) }
  def test_range_without_an_end = right { |f| [(3..).cover?(f.x), (..3).cover?(f.x), (...3).cover?(f.x)] }
  def test_case_with_numbers_and_ranges = right { |f| case f.x when -9, 4 then :number when 0..5 then :range when 6.. then :rest else :below end }
  def test_pattern = right { |f| case f.x; in 5 then :five; in 6..9 then :range; in _ then :rest end }
  def test_to_i = right { |f| f.x.to_i < 3 }
  def test_nil = right { |f| f.x.nil? }
  def test_plus = right { |f| [f.x + 4 < 3, 4 + f.x < 3] }
  def test_minus = right { |f| f.x - 4 < 3 }
  def test_times = right { |f| [f.x * 3 < 10, f.x * 3 == 9, 3 * f.x >= -10, f.x * 3 == 10] }
  def test_floor_division = right { |f| [f.x / 4 < 2, f.x / 4 == -1, f.x / 4 > -3] }
  def test_steps_in_a_row = right { |f| [((f.x + 3) * 2 - 1) / 5 <= 2, (f.x / 3 + 1) * 4 == 8] }
  def test_boundary_of_a_division = right { |f| f.x / 10 <= 1 ? :accept : :refer }
  def test_truth_of_a_number = right { |f| f.x ? :yes : :no }
  def test_safe_navigation = right { |f| f.x&.between?(1, 2) }
  def test_member_of_an_array = right { |f| [1, 5, -7].include?(f.x) }
  def test_a_big_constant = right { |f| f.x < 2**70 && f.x > -2**70 }

  def test_a_question_asked_twice_costs_no_path
    tree = Trace.run(schema { integer :x, 0..100 }) { |f| [f.x > 5, f.x > 5, f.x >= 6, f.x + 1 > 6] }
    assert_equal 2, tree.size
  end

  def test_all_ways_to_read_a_field
    s = schema { enum :state, %i[CA FL]; boolean :sprinklered }
    assert_equal 4, Trace.run(s) { |f| [f.state, f[:state], f.fetch(:state), f.sprinklered] }.size
  end

  # Everything else, each with the name of the field, the operation and the line.
  REFUSED = {
    :% => ->(f) { f.x % 5 }, :-@ => ->(f) { -f.x }, :** => ->(f) { f.x**2 }, abs: ->(f) { f.x.abs }, zero?: ->(f) { f.x.zero? },
    to_s: ->(f) { "#{f.x}" }, to_f: ->(f) { f.x.to_f }, fdiv: ->(f) { f.x.fdiv(2) }, div: ->(f) { f.x.div(2) }, is_a?: ->(f) { f.x.is_a?(Integer) },
    hash: ->(f) { { 5 => 1 }[f.x] }, :! => ->(f) { !f.x }, eql?: ->(f) { f.x.eql?(5) }, equal?: ->(f) { f.x.equal?(5) }, clamp: ->(f) { f.x.clamp(1, 3) },
    :& => ->(f) { f.x & 1 }, digits: ->(f) { f.x.digits }, times: ->(f) { f.x.times { 1 } }, instance_eval: ->(f) { f.x.instance_eval { 1 } },
    :* => ->(f) { f.x * -2 }, :/ => ->(f) { f.x / 0 }, :+ => ->(f) { f.x + 0.5 }, :< => ->(f) { f.x < 2.5 }, :== => ->(f) { f.x == 5.0 },
    :<=> => ->(f) { f.x <=> nil }, :- => ->(f) { 5 - f.x }, coerce: ->(f) { 5.5 < f.x }, return: ->(f) { { limit: f.x } }
  }.freeze

  REFUSED.each do |operation, method|
    define_method("test_refuses_#{operation}") do
      refusal = assert_refused(schema { integer :x, -25..25 }, field: :x, operation:, &method)
      assert_match(/\A#{Regexp.escape(__FILE__)}:\d+\z/, refusal.line)
      assert_includes refusal.message, refusal.line
    end
  end

  def test_the_line_is_the_one_of_the_operation
    line = __LINE__ + 3
    refusal = assert_refused(schema { integer :x, 0..9 }) do |f|
      limit = 5
      f.x % limit
    end
    assert_equal "#{__FILE__}:#{line}", refusal.line
  end

  def test_two_fields_cannot_be_compared
    s = schema { integer :a, 0..9; integer :b, 0..9 }
    assert_refused(s, field: "a, b", operation: :<) { |f| f.a < f.b }
    assert_refused(s, field: :a, operation: :+) { |f| f.a + f.b < 5 }
  end

  def test_an_undeclared_field = assert_refused(schema { integer :x, 0..9 }, field: :y, operation: :read) { |f| f.y > 1 }

  def test_facts_can_only_be_read_field_by_field
    s = schema { integer :x, 0..9 }
    assert_refused(s, field: :to_h) { |f| f.to_h[:x] }
    assert_refused(s, operation: :is_a?) { |f| f.is_a?(Hash) }
    assert_refused(s, operation: :!) { |f| !f }
    assert_refused(s, operation: :==) { |f| f == nil }
    assert_refused(s) { |f| case f; in { x: 5 } then 1; else 2 end }
    assert_refused(s, operation: :return) { |f| [f] }
  end
end
