require_relative "support/helper"

# Derived fields depend on each other. An applicant who cannot exist must never be a counterexample.
class ConstraintTest < Minitest::Test
  DOMAINS = { quoted: (0..5).to_a, effective: (0..5).to_a, owned: [*0..5, nil], founded: [*0..5, nil] }.freeze
  VALID = lambda do |f|
    f.quoted + 1 <= f.effective && (f.owned.nil? || f.founded.nil? || f.founded >= f.owned)
  end
  S = Underpin::Schema.define do
    integer :quoted, 0..5
    integer :effective, 0..5
    integer :owned, 0..5, missing: true
    integer :founded, 0..5, missing: true
    valid(&VALID)
  end

  def valid_ones = @valid_ones ||= everybody(DOMAINS).select { |facts| real(VALID, facts) }

  def test_a_difference_that_only_impossible_applicants_see_is_none
    old = ->(f) { !f.owned.nil? && f.owned > 3 && !f.founded.nil? && f.founded < 2 ? :decline : :accept }
    result = compare(S, old, ->(_) { :accept })
    assert result.equal?, result.to_s
    refute_same Diagram.from(Trace.run(S, &old)).root, Diagram.from(Trace.run(S) { |_| :accept }).root
  end

  def test_the_witness_is_the_smallest_possible_applicant
    result = compare(S, ->(f) { f.owned == 4 ? :refer : :accept }, ->(_) { :accept })
    assert_equal({ quoted: 0, effective: 1, owned: 4, founded: 4 }, result.witness.facts)
  end

  def test_random_boxes_against_everybody
    rng = Random.new(3)
    empty = 300.times.count do
      box = DOMAINS.keys.each_with_index.to_h { |_, level| [level, random_ranges(rng, level)] }
      inside = valid_ones.select { |facts| facts.values.each_with_index.all? { |v, l| box[l].any? { |a, b| (v || 6).between?(a, b) } } }
      point = S.constraint.smallest(box)
      assert inside.first == (point && S.facts_at(point)), box.inspect
      inside.empty?
    end
    assert_operator empty, :>, 20
    assert_operator empty, :<, 280
  end

  def test_all_relations_between_two_fields
    { :<  => ->(f) { f.a < f.b }, :<= => ->(f) { f.a <= f.b }, :> => ->(f) { f.a > f.b }, :>= => ->(f) { f.a >= f.b }, :== => ->(f) { f.a == f.b },
      :!= => ->(f) { f.a != f.b }, :<=> => ->(f) { (f.a <=> f.b) == 1 }, shifted: ->(f) { f.a - 2 >= f.b + 1 }, both: ->(f) { f.a < f.b && f.a + 3 > f.b } }.each do |name, valid|
      s = schema { integer(:a, 0..7); integer(:b, 0..7); valid(&valid) }
      everybody(a: (0..7).to_a, b: (0..7).to_a).each do |facts|
        found = s.constraint.smallest({ 0 => [[facts[:a]] * 2], 1 => [[facts[:b]] * 2] })
        assert_equal real(valid, facts), !found.nil?, "#{name} #{facts}"
      end
    end
  end

  def test_large_domains_cost_nothing
    s = schema { integer(:quoted, 0..1_000_000_000); integer(:effective, 0..1_000_000_000); valid { |f| f.quoted <= f.effective } }
    result = compare(s, ->(f) { f.quoted > 999_999_990 && f.effective < 999_999_995 ? :late : :fine }, ->(_) { :fine })
    assert_equal({ quoted: 999_999_991, effective: 999_999_991 }, result.witness.facts)
  end

  def test_a_product_of_fields_is_refused_in_a_constraint
    assert_raises(NotProvable) { schema { integer(:a, 0..7); integer(:b, 0..7); valid { |f| f.a * 2 <= f.b } } }
  end

  private

  def random_ranges(rng, level)
    points = (0..(level > 1 ? 6 : 5)).select { rng.rand < 0.3 }
    points = [rng.rand(6)] if points.empty?
    points.slice_when { |a, b| b > a + 1 }.map { |run| [run.first, run.last] }
  end
end
