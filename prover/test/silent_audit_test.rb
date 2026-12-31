require_relative "support/helper"
require "timeout"

# Hands an integer field to every public method of the common core classes, in the isolated process, and looks for one
# that answers something else than for the real integer. A new Ruby may bring such a method; this is how it shows.
class SilentAuditTest < Minitest::Test
  Pair = Struct.new(:a)
  Point = Data.define(:a)
  RECEIVERS = [7, 7.0, 7r, Complex(7), "7", :a, nil, true, [7], [[7]], [7, 3], { 7 => 1 }, { a: 7 }, 1..7, Set[7], Pair.new(7), Point.new(a: 7),
               Integer, Comparable, ->(v) { v }, [7].each, [7].lazy].freeze
  ARGUMENTS = { alone: ->(x) { [x] }, in_an_array: ->(x) { [[x]] }, in_a_hash: ->(x) { [{ a: x }] }, with_another: ->(x) { [x, 9] },
                in_a_struct: ->(x) { [Pair.new(x)] }, in_data: ->(x) { [Point.new(a: x)] }, in_a_range: ->(x) { [1..x] } }.freeze
  # They change classes, never end, or call whatever they are given.
  LEFT_OUT = %i[instance_eval instance_exec class_eval module_eval class_exec module_exec define_method define_singleton_method send __send__
                public_send undef_method remove_method alias_method extend include prepend refine const_set class_variable_set
                instance_variable_set cycle display freeze object_id __id__ hash].freeze
  S = Underpin::Schema.define { integer :x, 0..9 }

  def test_no_core_method_answers_without_asking
    wrong = isolated { calls.filter_map { |receiver, name, shape| silent?(receiver, name, ARGUMENTS[shape]) && "#{receiver.inspect}.#{name} #{shape}" } }
    assert_empty wrong
  end

  def test_the_audit_finds_what_is_not_guarded
    found = calls.select { |receiver, name, shape| receiver == [7] && %i[& - eql?].include?(name) && silent?(receiver, name, ARGUMENTS[shape]) }
    assert_equal %i[& - eql?], found.map { |_, name, _| name }.uniq.sort
  end

  private

  def calls = RECEIVERS.flat_map { |r| (r.public_methods - LEFT_OUT).product(ARGUMENTS.keys).map { |name, shape| [r, name, shape] } }

  def silent?(receiver, name, arguments)
    Timeout.timeout(5) do
      Trace.run(S, literals: (0..9).to_a) { |f| comparable(receiver.dup.public_send(name, *arguments.call(f.x))) }
    end
    false
  rescue NotProvable => refusal
    # A method that hands the field back has not answered anything; for the real integer it hands back a number.
    refusal.operation == :replay && !refusal.message.include?("the trace says :the_field")
  end

  # A collection may hold the field itself, so only its class and size are compared.
  def comparable(value)
    return :the_field if Underpin::Symbolic.symbolic?(value)
    case value
    when nil, true, false, Integer, Symbol, String, Float then value
    when Array, Hash, Set then [value.class.name, value.size]
    else value.class.name
    end
  end

  def isolated(&block)
    status, result = Isolated.send(:in_child) do
      Underpin::HiddenInputs.guard
      Underpin::SilentOperations.guard
      block.call
    end
    assert_equal :done, status, result
    result
  end
end
