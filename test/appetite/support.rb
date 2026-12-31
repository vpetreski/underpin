# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../monolith/packs/appetite/app/public/appetite/facts"
require_relative "../../monolith/packs/appetite/app/public/appetite/legacy"
require_relative "../../appetite/lib/appetite/evaluator"

module AppetiteSupport
  RULEBOOKS = File.expand_path("../../appetite/rulebooks", __dir__)
  DATES = %i[quoted_on effective_on founded_on owned_since systems_updated_on].freeze

  module_function

  def rulebook(version)
    Appetite::Rulebook.parse(File.binread(File.join(RULEBOOKS, format("v%02d.json", version))))
  end

  def evaluator(version) = Appetite::Evaluator.new(rulebook(version))
  def history = JSON.parse(File.read(File.join(RULEBOOKS, "history.json")))

  # history.json writes an applicant with text for dates and symbols.
  def applicant(written)
    written.to_h do |name, value|
      field = name.to_sym
      value = Date.iso8601(value) if value && DATES.include?(field)
      value = value.to_sym if %i[carrier line state kind].include?(field)
      [field, value]
    end
  end

  def show(applicant) = applicant.map { |field, value| "#{field}=#{value.is_a?(Date) ? value.iso8601 : value.inspect}" }.join(" ")
end

# Random applicants from a seed, weighted to where answers change: limits and their neighbours, anniversaries,
# the dates on which a rule starts, class codes with a rule of their own, and missing answers.
class Applicants
  LINES = {
    larkmoor: %i[bop gl wc], quillhaven: %i[gl wc auto], dunmarrow: %i[gl], fennimoor: %i[bop],
    velloway: %i[bop gl], tarnsey: %i[wc]
  }.freeze
  STATES = { velloway: %i[FL FL CA TX], tarnsey: %i[FL GA TX WY WY OH], quillhaven: %i[NY FL OH] }.freeze
  CLASSES = {
    larkmoor: %w[2022-457110 2017-447110 2022-722410 2022-459991 2017-453998 2022-722511 2022-541110 2022-311811 2022-812112],
    quillhaven: %w[2022-238160 2022-238220 2017-236118 2022-561730 2022-484110 2017-484121 2022-492110],
    dunmarrow: %w[2022-541110 2022-722410 2017-453998 2022-459991],
    fennimoor: %w[2022-722511 2017-722513 2022-332710 2017-337110 2022-458110 2017-454110 2022-713940 2022-311811],
    velloway: %w[2022-513210 2017-511210 2022-541511 2022-238220 2022-238210 2017-453998 2022-458110 2017-446110],
    tarnsey: %w[2022-238160 2022-484121 2022-236118 2022-238320 2022-722511 2017-454110 unknown]
  }.freeze
  LIMITS = {
    revenue: [0, 5_000_000, 5_000_999, 10_000_000, 10_000_999, 1_000_000_000],
    payroll: [0, 750_000, 1_500_000, 2_000_000, 5_000_000, 1_000_000_000],
    employees: [0, 1, 3, 4, 15, 50, 100_000], power_units: [0, 25, 100_000], owner_trade_years: [0, 3, 80],
    loss_count_3y: [0, 2, 100_000], loss_total_3y: [0, 20_000, 1_000_000_000],
    coast_feet: [0, 1_320, 50_000_000], online_pct: [0, 50, 100], liquor_pct: [0, 50, 100]
  }.freeze
  USUAL = {
    revenue: 100_000..4_900_000, payroll: 20_000..740_000, employees: 5..15, power_units: 0..20, owner_trade_years: 4..40,
    loss_count_3y: 0..1, loss_total_3y: 0..15_000, coast_feet: 2_000..900_000, online_pct: 0..40, liquor_pct: 0..40
  }.freeze
  OPENINGS = [Date.new(2027, 1, 1), Date.new(2027, 3, 1), Date.new(2028, 2, 29)].freeze
  OPTIONAL = [*LIMITS.keys, :founded_on, :owned_since, :building_cover, :sprinklered, :has_prior_wc, :year_built,
              :systems_updated_on].freeze

  def initialize(seed)
    @random = Random.new(seed)
  end

  def next
    carrier = pick(Appetite::Fields::CARRIERS)
    starts = day_near(pick(OPENINGS), 0.3)
    applicant = {
      carrier: carrier,
      line: chance(0.95) ? pick(LINES.fetch(carrier)) : pick(Appetite::Fields::LINES),
      state: chance(0.5) ? pick(STATES.fetch(carrier, Appetite::Fields::STATES)) : pick(Appetite::Fields::STATES),
      class_code: chance(0.7) ? pick(CLASSES.fetch(carrier)) : pick(Appetite::Fields::CLASS_CODES),
      kind: pick(Appetite::Fields::KINDS),
      quoted_on: [chance(0.5) ? day_near(OPENINGS.first, 0) : starts - @random.rand(0..90), starts].min,
      effective_on: starts,
      **numbers, **history(starts), **building(starts), has_prior_wc: chance(0.6)
    }
    forget(applicant)
  end

  private

  def pick(list) = list[@random.rand(list.size)]
  def chance(share) = @random.rand < share

  def numbers
    limits = pick([0.05, 0.3])
    LIMITS.to_h do |field, values|
      next [field, @random.rand(USUAL.fetch(field))] unless chance(limits)

      [field, (pick(values) + @random.rand(-1..1)).clamp(0, values.last)]
    end
  end

  def day_near(day, far) = chance(far) ? day + @random.rand(-300..700) : day + @random.rand(-2..2)

  # So many years before a day, give or take two days.
  def years_before(day, years) = [(day << (12 * years)) + @random.rand(-2..2), day].min

  def history(starts)
    founded, owned = Array.new(2) { years_before(starts, pick([0, 1, 2, 3, 3, 4, 12, 40])) }.sort
    { founded_on: founded, owned_since: chance(0.4) ? founded : owned }
  end

  def building(starts)
    built = starts.year - pick([0, 5, 14, 24, 25, 26, 27, 60])
    updated = years_before(starts, pick([0, 1, 14, 15, 16, 25, 40]))
    { building_cover: chance(0.8), sprinklered: chance(0.7), year_built: built,
      systems_updated_on: updated.year < built ? Date.new(built, 1, 1) : updated }
  end

  def forget(applicant)
    share = pick([0, 0, 0.04, 0.2])
    OPTIONAL.each { |field| applicant[field] = nil if chance(share) } if share > 0
    applicant
  end
end
