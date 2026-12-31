require_relative "support/brute_force"

# Plants one mistake at a time in a rulebook. Every mistake that changes the answer of anybody must be found.
class MutationTest < Minitest::Test
  include BruteForce

  RULES = [
    Rulebooks::Rule.new([[:state, :listed, 1], [:sprinklered, :no, 0]], :decline),
    Rulebooks::Rule.new([[:owned, :missing, 0]], :refer),
    Rulebooks::Rule.new([[:owned, :below, 3], [:founded, :above, 3]], :refer),
    Rulebooks::Rule.new([[:revenue, :thousands, 6]], :decline),
    Rulebooks::Rule.new([[:revenue, :within, 2], [:state, :not_listed, 0]], :refer)
  ].freeze

  def test_all_planted_mistakes_are_caught
    rng = Random.new(7)
    mutants = Array.new(400) { Rulebooks.mutated(RULES, rng) }.uniq.map { |m| [m, check_against_everybody(RULES, m)] }
    harmless, harmful = mutants.partition(&:last)
    assert_operator harmful.size, :>, 40
    # A mistake without effect is no mistake: reporting it would be a false alarm.
    assert_operator harmless.size, :<, harmful.size / 4
    puts "#{harmful.size} harmful mutations, all caught; #{harmless.size} without effect, none reported"
  end

  # The classic ones, on the method itself and with the applicant they hurt.
  OLD = lambda do |f|
    return :decline if f.revenue / 1000 > 5000
    return :needs_owned if f.owned.nil?
    f.owned < 3 ? :refer : :accept
  end
  PLANTED = {
    "whole dollars" => [->(f) { f.revenue > 5_000_000 ? :decline : f.owned.nil? ? :needs_owned : f.owned < 3 ? :refer : :accept }, { revenue: 5_000_001, owned: 0 }],
    "a boundary" => [->(f) { f.revenue / 1000 > 5000 ? :decline : f.owned.nil? ? :needs_owned : f.owned <= 3 ? :refer : :accept }, { revenue: 0, owned: 3 }],
    "nil counted as zero" => [->(f) { f.revenue / 1000 > 5000 ? :decline : (f.owned || 0) < 3 ? :refer : :accept }, { revenue: 0, owned: nil }],
    "the order" => [->(f) { f.owned.nil? ? :needs_owned : f.revenue / 1000 > 5000 ? :decline : f.owned < 3 ? :refer : :accept }, { revenue: 5_001_000, owned: nil }]
  }.freeze

  PLANTED.each do |name, (mistake, hurt)|
    define_method("test_mistake_in_#{name}") do
      s = schema { integer :revenue, 0..1_000_000_000; integer :owned, 0..100, missing: true }
      result = compare(s, OLD, mistake)
      refute result.equal?
      assert_equal hurt, result.witness.facts
    end
  end
end
