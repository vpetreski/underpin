# frozen_string_literal: true

require "minitest/autorun"
require_relative "../app/public/appetite/facts"

class FactsTest < Minitest::Test
  APPLICANT = {
    carrier: :larkmoor, line: :bop, state: :CA, class_code: "2022-722511", kind: :new_business,
    quoted_on: Date.new(2026, 12, 15), effective_on: Date.new(2027, 1, 1)
  }.freeze

  def derive(**changes) = Appetite::Facts.derive({ **APPLICANT, **changes })
  def years(from, to) = Appetite::Facts.whole_years(Date.iso8601(from), Date.iso8601(to))

  def refused(field, **changes)
    error = assert_raises(Appetite::Facts::Invalid) { derive(**changes) }
    assert_equal field, error.field
    error
  end

  def test_a_year_is_complete_on_the_anniversary_and_not_the_day_before
    assert_equal 2, years("2024-03-15", "2027-03-14")
    assert_equal 3, years("2024-03-15", "2027-03-15")
    assert_equal 3, years("2024-03-15", "2027-03-16")
    assert_equal 0, years("2027-03-15", "2027-03-15")
  end

  def test_the_turn_of_the_year
    assert_equal 0, years("2026-12-31", "2027-01-01")
    assert_equal 0, years("2026-01-01", "2026-12-31")
    assert_equal 1, years("2026-01-01", "2027-01-01")
  end

  def test_29_february_has_its_anniversary_on_1_march_except_in_a_leap_year
    assert_equal 2, years("2024-02-29", "2027-02-28")
    assert_equal 3, years("2024-02-29", "2027-03-01")
    assert_equal 3, years("2024-02-29", "2028-02-28")
    assert_equal 4, years("2024-02-29", "2028-02-29")
  end

  def test_a_leap_day_as_the_first_day_of_the_policy
    assert_equal 4, years("2024-02-28", "2028-02-29")
    assert_equal 3, years("2024-03-01", "2028-02-29")
  end

  def test_2100_is_not_a_leap_year_and_2000_was
    assert_equal 3, years("2096-02-29", "2100-02-28")
    assert_equal 4, years("2096-02-29", "2100-03-01")
    assert_equal 27, years("2000-02-29", "2027-03-01")
  end

  def test_ages_are_counted_to_the_start_of_the_policy_not_to_the_quote
    facts = derive(founded_on: Date.new(2024, 1, 1), quoted_on: Date.new(2026, 12, 31))

    assert_equal 3, facts.years_in_business
  end

  def test_building_age_is_a_difference_of_years_and_the_age_of_its_systems_is_counted_in_days
    facts = derive(year_built: 2001, systems_updated_on: Date.new(2012, 1, 2))

    assert_equal 26, facts.building_age
    assert_equal 14, facts.systems_age
  end

  def test_dates_become_day_numbers
    facts = derive

    assert_equal 2_461_407, facts.effective_on
    assert_equal 17, facts.effective_on - facts.quoted_on
  end

  def test_a_missing_answer_stays_missing_and_zero_stays_zero
    missing = derive
    zero = derive(founded_on: Date.new(2027, 1, 1), revenue: 0)

    Appetite::Fields::OPTIONAL.each_key { |field| assert_nil missing.public_send(field), field }
    assert_equal 0, zero.years_in_business
    assert_equal 0, zero.revenue
  end

  def test_an_applicant_without_the_required_answers_is_refused
    Appetite::Fields::REQUIRED.each_key { |field| refused(field, field => nil) }
  end

  def test_a_contradiction_is_refused
    refused(:quoted_on, quoted_on: Date.new(2027, 1, 2))
    refused(:founded_on, founded_on: Date.new(2027, 1, 2))
    refused(:owned_since, owned_since: Date.new(2027, 1, 2))
    refused(:owned_since, founded_on: Date.new(2020, 5, 2), owned_since: Date.new(2020, 5, 1))
    refused(:year_built, year_built: 2028)
    refused(:systems_updated_on, year_built: 2010, systems_updated_on: Date.new(2009, 12, 31))
  end

  def test_the_edges_of_the_domain
    assert_equal 1_000_000_000, derive(revenue: 1_000_000_000).revenue
    refused(:revenue, revenue: 1_000_000_001)
    refused(:revenue, revenue: -1)
    refused(:revenue, revenue: 5.0)
    refused(:online_pct, online_pct: 101)
    refused(:sprinklered, sprinklered: "yes")
    refused(:state, state: :NV)
    refused(:effective_on, effective_on: Date.new(2100, 1, 1))
    refused(:founded_on, founded_on: "2020-01-01")
  end

  def test_an_age_outside_the_domain_names_the_answer_it_comes_from
    long_ago = Date.new(1500, 1, 1)
    refused(:founded_on, founded_on: long_ago)
    refused(:owned_since, owned_since: long_ago)
    refused(:year_built, year_built: 1500)
    refused(:systems_updated_on, systems_updated_on: long_ago)
  end

  def test_a_class_code_that_is_not_listed_is_unknown
    assert_equal "2017-454110", derive(class_code: "2017-454110").class_code
    assert_equal "unknown", derive(class_code: "2022-454110").class_code
    assert_equal "unknown", derive(class_code: "722511").class_code
    assert_equal "unknown", derive(class_code: "unknown").class_code
  end

  def test_a_refusal_never_repeats_the_value
    refute_includes refused(:revenue, revenue: -987_654).message, "987654"
  end

  # The two relations that a proof may assume. Every pair of dates near an anniversary, leap days included.
  def test_the_declared_relations_always_hold
    days = [Date.new(2023, 2, 28), Date.new(2024, 2, 28), Date.new(2024, 2, 29), Date.new(2024, 3, 1),
            Date.new(2024, 12, 31), Date.new(2025, 1, 1), Date.new(2026, 12, 31)]
    starts = [Date.new(2027, 2, 28), Date.new(2027, 3, 1), Date.new(2028, 2, 29), Date.new(2028, 12, 31)]
    days.product(days, starts).each do |first, second, start|
      next if second < first

      facts = derive(effective_on: start, founded_on: first, owned_since: second,
                     year_built: first.year, systems_updated_on: second)
      assert_operator facts.years_owned, :<=, facts.years_in_business
      assert_operator facts.systems_age, :<=, facts.building_age
    end
  end
end
