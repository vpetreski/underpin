require_relative "support/helper"

class CompareTest < Minitest::Test
  S = Underpin::Schema.define do
    enum :state, %i[CA FL GA NY TX]
    integer :revenue, 0..1_000_000_000, missing: true
    boolean :sprinklered, missing: true
  end

  def answer(outcome, field: nil, reason: :none) = { outcome:, field:, reason: }

  def test_equal
    result = compare(S, ->(f) { answer(f.state == :FL ? :refer : :accept) }, ->(f) { answer({ FL: :refer }.fetch(f.state, :accept)) })
    assert result.equal?
    assert_nil result.witness
    assert_equal "equal for every valid applicant", result.to_s
    assert result.equal?(result)
  end

  def test_the_witness_has_both_answers
    old = ->(f) { f.revenue.nil? ? answer(:needs_answer, field: :revenue) : answer(f.revenue / 1000 <= 5000 ? :accept : :refer) }
    new = ->(f) { f.revenue.nil? ? answer(:needs_answer, field: :revenue) : answer(f.revenue <= 5_000_000 ? :accept : :refer) }
    result = compare(S, old, new)
    refute result.equal?
    assert_equal({ state: :CA, revenue: 5_000_001, sprinklered: false }, result.witness.facts)
    assert_equal [:accept, :refer], [result.witness.old[:outcome], result.witness.new[:outcome]]
    assert_equal "revenue: 5,000,001 to 5,000,999 => accept (none) becomes refer (none)", result.to_s
  end

  def test_the_field_asked_for_is_part_of_the_answer
    result = compare(S, ->(_) { answer(:needs_answer, field: :revenue) }, ->(_) { answer(:needs_answer, field: :sprinklered) })
    refute result.equal?
    assert_equal "everybody => needs_answer revenue (none) becomes needs_answer sprinklered (none)", result.to_s
  end

  def test_another_reason_is_reported_and_does_not_block
    result = compare(S, ->(_) { answer(:decline, reason: :size) }, ->(f) { answer(:decline, reason: f.state == :TX ? :texas : :size) })
    assert result.equal?
    assert_equal ["state: TX => decline (size) becomes decline (texas)"], result.reason_changes.map(&:to_s)
  end

  def test_regions_in_words
    old = ->(_) { :accept }
    words = lambda do |&changed|
      compare(S, old, ->(f) { changed.call(f) ? :refer : :accept }).regions.map(&:conditions)
    end
    assert_equal [{ state: "anything but NY" }], words.call { |f| f.state != :NY }
    assert_equal [{ state: "CA, TX" }], words.call { |f| %i[CA TX].include?(f.state) }
    assert_equal [{ sprinklered: "missing" }], words.call { |f| f.sprinklered.nil? }
    assert_equal [{ revenue: "missing" }], words.call { |f| f.revenue.nil? }
    assert_equal [{ revenue: "any number" }], words.call { |f| f.revenue }
    assert_equal [{ revenue: "up to 9999" }], words.call { |f| f.revenue && f.revenue < 10_000 }
    assert_equal [{ revenue: "250,001 or more or missing" }], words.call { |f| f.revenue.nil? || f.revenue > 250_000 }
    assert_equal [{ revenue: "3 or 7 to 9" }], words.call { |f| f.revenue == 3 || (7..9).cover?(f.revenue || 0) }
  end

  def test_an_error_on_one_side_is_a_difference
    result = compare(S, ->(_) { :accept }, ->(f) { f.state == :GA ? raise(ArgumentError) : :accept })
    assert_equal "state: GA => :accept becomes raises ArgumentError", result.to_s
  end

  def test_both_sides_need_the_same_schema
    other = schema { boolean :sprinklered }
    assert_raises(ArgumentError) { Compare.call(Diagram.from(Trace.run(S) { 1 }), Diagram.from(Trace.run(other) { 1 })) }
  end

  # The method changes after it was traced: the two real methods no longer give the two answers.
  def test_a_witness_the_real_methods_do_not_confirm_is_not_shown
    late = :refer
    old, new = Diagram.from(Trace.run(S) { :accept }), Diagram.from(Trace.run(S) { late })
    late = :accept
    assert_raises(NotProvable) { Compare.call(old, new) }
  end
end
