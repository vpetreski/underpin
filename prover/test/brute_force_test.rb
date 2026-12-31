require_relative "support/brute_force"

class BruteForceTest < Minitest::Test
  include BruteForce

  PAIRS = Integer(ENV.fetch("PAIRS", 2_000))
  SEED = Integer(ENV.fetch("PAIRS_SEED", 1))

  def test_compare_agrees_with_asking_everybody
    rng = Random.new(SEED)
    equal = PAIRS.times.count do
      old = Rulebooks.random(rng)
      check_against_everybody(old, rng.rand(4).zero? ? Rulebooks.random(rng) : Rulebooks.rewritten(old, rng))
    end
    # A test in which one verdict hardly occurs would prove little about it.
    assert_operator equal, :>, PAIRS / 5
    assert_operator PAIRS - equal, :>, PAIRS / 5
    puts "#{PAIRS} pairs with seed #{SEED}: #{equal} equal, #{PAIRS - equal} different"
  end
end
