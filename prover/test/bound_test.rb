require_relative "support/helper"

class BoundTest < Minitest::Test
  Bound = Underpin::Bound

  # Without a mismatch the bound has a closed form: 1 - (alpha B(a, b + n) / B(a, b))^(1 / n), and B(1, m) = 1 / m.
  def test_the_closed_form_without_mismatches
    [[1, 1], [1, 1000]].product([1, 100, 10_000, 1_000_000]).each do |(a, b), n|
      expected = 1 - (0.05 * b / (b + n))**(1.0 / n)
      assert_in_delta expected, Bound.upper(mismatches: 0, requests: n, prior: [a, b]), 1e-8
    end
  end

  def test_4741_clean_requests_for_a_tenth_of_a_percent
    assert_operator Bound.upper(mismatches: 0, requests: 4_741), :<=, 0.001
    assert_operator Bound.upper(mismatches: 0, requests: 4_740), :>, 0.001
  end

  # Values computed separately in Python from the same mixture.
  def test_values_with_mismatches
    { [1, 1_000, [1, 1]] => 1.235e-2, [1, 1_000, [1, 1000]] => 6.192e-3, [3, 10_000, [1, 1]] => 1.928e-3, [3, 10_000, [1, 1000]] => 1.111e-3 }.each do |(k, n, prior), value|
      assert_in_delta value, Bound.upper(mismatches: k, requests: n, prior:), value * 1e-3
    end
  end

  def test_it_moves_the_right_way
    upper = ->(k, n, alpha = 0.05) { Bound.upper(mismatches: k, requests: n, alpha:) }
    assert_operator upper[0, 100], :>, upper[0, 200]
    assert_operator upper[0, 200], :<, upper[1, 200]
    assert_operator upper[1, 200], :<, upper[1, 200, 0.01]
    assert_operator upper[7, 200], :>, 7 / 200.0
    assert_equal 1.0, upper[0, 0]
    assert_equal 1.0, upper[5, 5]
  end

  def test_what_is_no_count
    [[-1, 5], [6, 5], [1.5, 5]].each { |k, n| assert_raises(ArgumentError) { Bound.upper(mismatches: k, requests: n) } }
    assert_raises(ArgumentError) { Bound.upper(mismatches: 0, requests: 5, alpha: 0) }
    assert_raises(ArgumentError) { Bound.upper(mismatches: 0, requests: 5, prior: [0, 1]) }
  end

  # The chance that the bound is below the true rate at any moment up to the last request, when it is read after
  # every one. This is no simulation: the chance of every count of mismatches is carried from request to request.
  def chance_of_ever_being_wrong(rate, last, &upper)
    chances = [1.0]
    wrong = 0.0
    too_low = -1 # with this many mismatches or fewer, the bound is below the rate
    1.upto(last) do |n|
      following = Array.new(chances.size + 1, 0.0)
      chances.each_with_index do |c, k|
        next if c.zero?
        following[k] += c * (1 - rate)
        following[k + 1] += c * rate
      end
      chances = following
      too_low += 1 while too_low + 1 < n && upper.call(too_low + 1, n) < rate
      (0..too_low).each { |k| wrong += chances[k]; chances[k] = 0.0 } # counted once, then out
      chances.pop while chances.size > 1 && chances.last < 1e-15
    end
    wrong
  end

  def test_it_holds_under_constant_peeking
    [[0.02, [1, 1]], [0.02, [1, 50]], [0.01, [1, 1000]]].each do |rate, prior|
      wrong = chance_of_ever_being_wrong(rate, 3_000) { |k, n| Bound.upper(mismatches: k, requests: n, prior:) }
      assert_operator wrong, :<=, 0.05, "rate #{rate}, prior #{prior}"
      assert_operator wrong, :>, 0, "a bound that is never wrong at all was not tested"
    end
  end

  # The same count shows what goes wrong with the usual bound, which is meant for a single look.
  def test_the_usual_bound_does_not_hold_under_peeking
    # Clopper-Pearson is below the rate exactly when this few mismatches had a chance of at most alpha.
    single_look = lambda do |k, n, rate = 0.02|
      term = (1 - rate)**n
      sum = term
      (1..k).each { |i| sum += (term *= (n - i + 1).fdiv(i) * rate / (1 - rate)) }
      sum <= 0.05 ? 0 : 1
    end
    assert_operator chance_of_ever_being_wrong(0.02, 3_000, &single_look), :>, 0.15
  end
end
