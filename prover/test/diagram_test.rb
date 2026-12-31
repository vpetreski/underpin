require_relative "support/brute_force"

class DiagramTest < Minitest::Test
  include BruteForce

  S = Underpin::Schema.define do
    enum :state, %i[ca fl ny]
    integer :age, 0..120
    integer :size, 0..50
  end

  def root(&method) = Diagram.from(Trace.run(S, &method)).root

  # With one yes-or-no variable per comparison these two would differ, by somebody older than 65 and younger than 60.
  def test_a_redundant_comparison_leaves_no_trace
    assert_same root { |f| f.age >= 60 && f.age >= 65 ? :refer : :accept }, root { |f| f.age >= 65 ? :refer : :accept }
  end

  def test_the_order_of_the_questions_does_not_matter
    one = root { |f| f.age > 65 ? (f.state == :fl ? :decline : :refer) : (f.size > 9 ? :refer : :accept) }
    other = root do |f|
      large = f.size > 9
      next(f.age > 65 ? :decline : large ? :refer : :accept) if f.state == :fl
      f.age <= 65 && !large ? :accept : :refer
    end
    assert_same one, other
  end

  def test_a_field_that_does_not_matter_disappears
    assert_same root { |_| :accept }, root { |f| f.state == :ca || f.age > 3 || f.size < 4 ? :accept : :accept }
  end

  def test_answers_of_another_type_are_other_answers
    refute_same root { |_| 1 }, root { |_| 1.0 }
  end

  # Same root exactly when every applicant gets the same answer, here for all applicants and not only the valid ones.
  def test_same_root_means_same_answers_and_the_reverse
    everyone = Rulebooks::DOMAINS.values.then { |first, *rest| first.product(*rest) }.map { |v| Rulebooks::Applicant.new(*v) }
    rng = Random.new(5)
    same = 200.times.count do
      old = Rulebooks.random(rng)
      new = Rulebooks.rewritten(old, rng)
      one, other = diagram(old), diagram(new)
      agree = everyone.all? { |a| Rulebooks.decide(old, a) == Rulebooks.decide(new, a) }
      assert_equal agree, one.root.equal?(other.root), [old, new].inspect
      everyone.sample(50, random: rng).each { |a| assert_equal Rulebooks.decide(old, a), one.decide(a.to_h) }
      agree
    end
    assert_operator same, :>, 20
    assert_operator same, :<, 180
  end

  def test_the_diagram_is_smaller_than_the_tree
    tree = Trace.run(S) { |f| 40.times.count { |i| f.size == i } }
    assert_equal 41, tree.size
    assert_equal 3, Diagram.from(tree).size
  end
end
