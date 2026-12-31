# frozen_string_literal: true

require "minitest/autorun"
require_relative "../lib/appetite/evaluator"

class EvaluatorTest < Minitest::Test
  CLASSES = { "plain" => ["541110"], "split" => %w[459991 459999], "2017-shops" => %w[459999 455219] }.freeze

  def decide(rules, **facts)
    rules = [*rules, { "when" => [], "then" => { "outcome" => "accept", "field" => nil, "reason" => "ok" } }]
    book = Appetite::Rulebook.new({ "version" => 1, "classes" => CLASSES, "carriers" => { "velloway" => rules } }, id: "test")
    all = Appetite::Inputs.members.to_h { |field| [field, nil] }
    Appetite::Evaluator.new(book).decide(Appetite::Inputs.new(**all, carrier: :velloway, class_code: "plain", **facts))[:outcome]
  end

  def decline(*conditions) = { "when" => conditions, "then" => { "outcome" => "decline", "field" => nil, "reason" => "no" } }

  def declined?(condition, **facts) = decide([decline(condition)], **facts) == :decline

  def test_comparisons_at_the_limit
    { "above" => [false, false, true], "at_least" => [false, true, true],
      "below" => [true, false, false], "at_most" => [true, true, false] }.each do |operator, expected|
      condition = { "field" => "revenue", operator => 100 }
      assert_equal expected, [99, 100, 101].map { |revenue| declined?(condition, revenue: revenue) }, operator
    end
  end

  def test_a_day_is_before_a_date
    condition = { "field" => "effective_on", "before" => "2027-01-01" }

    assert declined?(condition, effective_on: Date.new(2026, 12, 31).jd)
    refute declined?(condition, effective_on: Date.new(2027, 1, 1).jd)
  end

  def test_a_missing_value_fits_nothing_but_missing
    assert declined?({ "field" => "revenue", "missing" => true })
    refute declined?({ "field" => "revenue", "missing" => true }, revenue: 0)
    %w[above at_least below at_most].each { |operator| refute declined?({ "field" => "revenue", operator => 0 }), operator }
    refute declined?({ "field" => "sprinklered", "is" => false })
    assert declined?({ "field" => "sprinklered", "is" => false }, sprinklered: false)
    refute declined?({ "field" => "sprinklered", "missing" => true }, sprinklered: false)
  end

  def test_all_conditions_have_to_fit_and_the_first_rule_wins
    both = decline({ "field" => "revenue", "above" => 10 }, { "field" => "employees", "above" => 5 })
    refer = { "when" => [{ "field" => "revenue", "above" => 0 }], "then" => { "outcome" => "refer", "field" => nil, "reason" => "look" } }

    assert_equal :refer, decide([both, refer], revenue: 11, employees: 5)
    assert_equal :decline, decide([both, refer], revenue: 11, employees: 6)
    assert_equal :refer, decide([refer, both], revenue: 11, employees: 6)
  end

  def test_a_split_class_is_a_question_only_where_its_parts_differ
    smoke = [decline({ "field" => "class", "in" => ["459991"] })]
    not_smoke = [decline({ "field" => "class", "not_in" => ["459991"] })]

    assert_equal :needs_answer, decide(smoke, class_code: "split")
    assert_equal :needs_answer, decide(not_smoke, class_code: "split")
    assert_equal :accept, decide(smoke, class_code: "2017-shops")
    assert_equal :decline, decide(not_smoke, class_code: "2017-shops")
    assert_equal :decline, decide([decline({ "field" => "class", "in" => %w[459991 459999] })], class_code: "split")
  end
end
