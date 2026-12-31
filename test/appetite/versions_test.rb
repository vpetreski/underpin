# frozen_string_literal: true

require_relative "support"

# Every version after the first repairs one mistake. The regions below say, without looking at a rulebook, which
# applicants that may touch and what may become of them.
class VersionsTest < Minitest::Test
  COUNT = Integer(ENV.fetch("APPLICANTS_PER_VERSION", "60000"))
  SHOPS = %w[
    2022-311811 2022-445110 2022-445131 2022-445320 2022-449210 2022-455219 2022-456110 2022-457110 2022-458110 2022-459991
    2022-459999 2017-311811 2017-445110 2017-445120 2017-445310 2017-443141 2017-443142 2017-452319 2017-453991 2017-453998
    2017-446110 2017-447110 2017-448110 2017-448120 2017-448130 2017-448140 2017-448150 2017-448190
  ].freeze
  RESTAURANTS = %w[722511 722513 722515].flat_map { |code| ["2022-#{code}", "2017-#{code}"] }.freeze
  MANUFACTURERS = %w[332710 337110].flat_map { |code| ["2022-#{code}", "2017-#{code}"] }.freeze
  NEW_YEAR = Date.new(2027, 1, 1).jd
  MARCH = Date.new(2027, 3, 1).jd

  Region = Data.define(:quirk, :inside, :changes)
  REGIONS = [
    Region.new(1, ->(f) { %w[2017-453998 2017-454110 2017-515120 2017-519130].include?(f.class_code) },
               { accept: [:needs_answer], refer: [:needs_answer], decline: [:needs_answer] }),
    Region.new(2, ->(f) { f.carrier == :fennimoor && SHOPS.include?(f.class_code) && (f.online_pct.nil? || f.online_pct > 50) },
               { accept: %i[refer needs_answer], decline: [:needs_answer] }),
    Region.new(3, ->(f) { f.carrier == :velloway && %w[2022-513210 2017-511210].include?(f.class_code) },
               { decline: [:accept] }),
    Region.new(4, ->(f) { f.carrier == :larkmoor && %w[2022-457110 2017-447110].include?(f.class_code) },
               { accept: [:decline], refer: [:decline] }),
    Region.new(5, ->(f) { f.carrier == :velloway && f.revenue == 5_000_000 }, { accept: [:decline] }),
    Region.new(6, ->(f) { f.carrier == :larkmoor && [5_000_001..5_000_999, 10_000_001..10_000_999].any? { |r| r.cover?(f.revenue) } },
               { accept: [:refer], refer: [:decline] }),
    Region.new(7, ->(f) { f.carrier == :fennimoor && RESTAURANTS.include?(f.class_code) && f.years_in_business.nil? },
               { decline: [:needs_answer] }),
    Region.new(8, ->(f) { f.carrier == :quillhaven && (f.years_owned.nil? || f.years_owned != f.years_in_business) },
               { accept: %i[refer decline needs_answer], refer: %i[decline needs_answer], decline: [:needs_answer],
                 needs_answer: %i[accept refer decline needs_answer] }),
    Region.new(9, ->(f) { f.carrier == :fennimoor && f.building_cover &&
                          (f.building_age.nil? || (f.sprinklered.nil? && MANUFACTURERS.include?(f.class_code))) },
               { accept: [:needs_answer], refer: [:needs_answer], decline: [:needs_answer], needs_answer: [:needs_answer] }),
    Region.new(10, ->(f) { f.carrier == :tarnsey && f.state == :WY }, { accept: [:refer] }),
    Region.new(11, ->(f) { f.carrier == :tarnsey && f.state == :TX && !f.has_prior_wc },
               { decline: %i[accept refer decline], needs_answer: %i[accept refer decline] }),
    Region.new(12, lambda { |f|
      late_renewal = f.kind == :renewal && f.effective_on < MARCH
      f.carrier == :velloway && f.state == :FL &&
        (f.quoted_on < NEW_YEAR ? f.effective_on >= NEW_YEAR && !late_renewal : late_renewal)
    }, { not_offered: %i[accept decline needs_answer], accept: [:not_offered], decline: [:not_offered], needs_answer: [:not_offered] })
  ].freeze

  def self.sample
    @sample ||= begin
      applicants = Applicants.new(20_270_101)
      Array.new(COUNT) { Appetite::Facts.derive(applicants.next) }
    end
  end

  REGIONS.each do |region|
    define_method("test_version_#{region.quirk + 1}_changes_only_what_quirk_#{region.quirk}_names") do
      before = AppetiteSupport.evaluator(region.quirk)
      after = AppetiteSupport.evaluator(region.quirk + 1)
      changed = 0
      self.class.sample.each do |facts|
        old = before.decide(facts)
        new = after.decide(facts)
        next if old.values_at(:outcome, :field) == new.values_at(:outcome, :field)

        changed += 1
        assert region.inside.(facts), "outside the region: #{old} became #{new} for #{facts}"
        assert_includes region.changes.fetch(old[:outcome], []), new[:outcome], "#{old} became #{new} for #{facts}"
      end
      assert_operator changed, :>=, 5, "the sample hardly reached this change"
    end
  end

  # history.json: the witness gets the old answer from the old method and from every version before the repair,
  # and the new one from every version after it.
  EXPECTED = {
    1 => [[:accept, nil], [:needs_answer, :class_code]],
    2 => [[:accept, nil], [:refer, nil]],
    3 => [[:decline, nil], [:accept, nil]],
    4 => [[:accept, nil], [:decline, nil]],
    5 => [[:accept, nil], [:decline, nil]],
    6 => [[:accept, nil], [:refer, nil]],
    7 => [[:decline, nil], [:needs_answer, :founded_on]],
    8 => [[:accept, nil], [:refer, nil]],
    9 => [[:accept, nil], [:needs_answer, :year_built]],
    10 => [[:accept, nil], [:refer, nil]],
    11 => [[:decline, nil], [:accept, nil]],
    12 => [[:not_offered, nil], [:accept, nil]]
  }.freeze

  EXPECTED.each do |quirk, (old, new)|
    define_method("test_the_witness_of_quirk_#{quirk}") do
      entry = AppetiteSupport.history.find { |version| version["quirk"] == quirk }
      facts = Appetite::Facts.derive(AppetiteSupport.applicant(entry["witness"]))

      assert_equal old, Appetite::Legacy.decide(facts).values_at(:outcome, :field)
      (1..13).each do |version|
        answer = AppetiteSupport.evaluator(version).decide(facts).values_at(:outcome, :field)
        assert_equal version <= quirk ? old : new, answer, "version #{version}"
      end
    end
  end

  def test_the_vape_shop_is_declined_once_it_has_said_what_it_is
    entry = AppetiteSupport.history.find { |version| version["quirk"] == 1 }
    facts = Appetite::Facts.derive({ **AppetiteSupport.applicant(entry["witness"]), class_code: "2022-459991" })

    assert_equal :decline, AppetiteSupport.evaluator(2).decide(facts)[:outcome]
  end

  def test_a_split_code_is_not_asked_about_where_it_makes_no_difference
    base = AppetiteSupport.applicant(AppetiteSupport.history.last["witness"])
    { tarnsey: [:wc, :accept], fennimoor: [:bop, :accept], quillhaven: [:gl, :decline] }.each do |carrier, (line, outcome)|
      facts = Appetite::Facts.derive({ **base, carrier: carrier, line: line, state: :IL, class_code: "2017-453998" })
      assert_equal outcome, AppetiteSupport.evaluator(13).decide(facts)[:outcome], carrier
    end
  end
end
