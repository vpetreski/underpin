require_relative "support/helper"

class SchemaTest < Minitest::Test
  def test_it_knows_its_fields_and_their_order
    s = schema do
      enum :state, %i[CA FL]
      integer :revenue, 0..10, missing: true
      boolean :sprinklered
    end
    assert_equal %i[state revenue sprinklered], s.fields.map(&:name)
    assert_equal "state: one of :CA :FL\nrevenue: 0..10 or missing\nsprinklered: one of false true", s.to_s
  end

  def test_a_field_is_missing_only_when_declared_so
    domains = { a: [1, 2, nil], b: [true, false] }
    s = schema { integer(:a, 1..2, missing: true); boolean(:b) }
    diagram = assert_traced_right(s, domains) { |f| [f.a.nil?, f.b.nil?] }
    assert_raises(ArgumentError) { diagram.schema[:b].position(nil) }
  end

  def test_enum_values_may_be_pairs_and_cannot_be_changed
    s = schema { enum :class_code, [[2017, "453998"], [2022, "459991"], :unknown] }
    assert_traced_right(s, { class_code: [[2017, "453998"], [2022, "459991"], :unknown] }) do |f|
      f.class_code == [2022, "459991"] ? :vape : :other
    end
    tree = Trace.run(s) { |f| f.class_code == :unknown || (f.class_code[1] << "0") }
    assert_equal ["raises FrozenError"], tree.leaves.map { |l| l.answer.to_s }.uniq - ["true"]
  end

  def test_what_cannot_be_a_schema
    assert_raises(ArgumentError) { schema {} }
    assert_raises(ArgumentError) { schema { enum :state, [] } }
    assert_raises(ArgumentError) { schema { enum :state, %i[CA CA] } }
    assert_raises(ArgumentError) { schema { enum :state, [:CA, nil] } }
    assert_raises(ArgumentError) { schema { integer :a, 0... 5 } }
    assert_raises(ArgumentError) { schema { integer :a, 0.. } }
    assert_raises(ArgumentError) { schema { integer :a, 5..1 } }
    assert_raises(ArgumentError) { schema { boolean(:a); boolean(:a) } }
    assert_raises(ArgumentError) { schema { boolean :fetch } }
  end

  def test_a_constraint_that_nobody_meets_would_prove_everything_and_is_refused
    assert_raises(ArgumentError) { schema { integer(:a, 0..5); valid { |f| f.a > 5 } } }
    assert_raises(ArgumentError) { schema { integer(:a, 0..5); integer(:b, 0..5); valid { |f| f.a < f.b && f.b < f.a } } }
  end

  def test_a_constraint_answers_true_or_false
    assert_raises(NotProvable) { schema { integer(:a, 0..5); valid { |f| f.a > 2 ? 1 : nil } } }
  end
end
