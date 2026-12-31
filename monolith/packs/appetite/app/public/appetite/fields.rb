# frozen_string_literal: true

module Appetite
  # The declared domain of the facts. Everything that is said about appetite, by a test or by a proof, is said
  # about applicants inside these lists and ranges. Facts.derive lets nothing else through.
  module Fields
    CARRIERS = %i[larkmoor quillhaven dunmarrow fennimoor velloway tarnsey].freeze
    LINES = %i[bop gl wc auto].freeze
    STATES = %i[CA FL GA IL NY OH PA TX WA WY].freeze
    KINDS = %i[new_business renewal].freeze

    # NAICS codes that mean the same in the 2017 and in the 2022 edition.
    UNCHANGED = %w[
      236118 236220 238160 238210 238220 238320 561730
      561720 811111 811121 812112
      484110 484121 492110
      722511 722513 722515 722410 722330 311811
      445110
      541110 541211 541511 541611
      713940 624410 332710 337110
    ].freeze
    ONLY_2022 = %w[445131 445320 449210 455219 456110 457110 458110 459991 459999 513210 516210].freeze
    ONLY_2017 = %w[
      445120 445310 443141 443142 452319 453998 446110 447110
      448110 448120 448130 448140 448150 448190 453991 454110
      511210 515111 515120 515210 519110 519130
    ].freeze
    UNKNOWN_CLASS = "unknown"
    CLASS_CODES = [
      *(UNCHANGED + ONLY_2022).map { |code| "2022-#{code}" },
      *(UNCHANGED + ONLY_2017).map { |code| "2017-#{code}" },
      UNKNOWN_CLASS
    ].map(&:freeze).freeze

    BOOLEAN = [true, false].freeze
    MONEY = (0..1_000_000_000)
    COUNT = (0..100_000)
    PERCENT = (0..100)
    YEARS = (0..500)
    # Julian day numbers, as Date#jd gives them: 2000-01-01 to 2099-12-31.
    DAYS = (2_451_545..2_488_069)

    REQUIRED = {
      carrier: CARRIERS, line: LINES, state: STATES, class_code: CLASS_CODES, kind: KINDS,
      quoted_on: DAYS, effective_on: DAYS
    }.freeze
    OPTIONAL = {
      revenue: MONEY, payroll: MONEY, employees: COUNT, power_units: COUNT,
      years_in_business: YEARS, years_owned: YEARS, owner_trade_years: (0..80),
      loss_count_3y: COUNT, loss_total_3y: MONEY,
      building_cover: BOOLEAN, building_age: YEARS, systems_age: YEARS, sprinklered: BOOLEAN,
      coast_feet: (0..50_000_000), online_pct: PERCENT, liquor_pct: PERCENT, has_prior_wc: BOOLEAN
    }.freeze
    DOMAIN = REQUIRED.merge(OPTIONAL).freeze
  end
end
