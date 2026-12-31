# frozen_string_literal: true

require_relative "support"

# The rules in examples, written down by hand. Each row changes a clean applicant and says what the old code
# answers. Both implementations have to agree with the table, and the table has to reach every rule.
class GoldenTest < Minitest::Test
  CLEAN = {
    state: :IL, class_code: "2022-541110", kind: :new_business,
    quoted_on: Date.new(2027, 2, 1), effective_on: Date.new(2027, 3, 15),
    revenue: 800_000, payroll: 300_000, employees: 8, power_units: 2,
    founded_on: Date.new(2012, 5, 1), owned_since: Date.new(2012, 5, 1), owner_trade_years: 15,
    loss_count_3y: 0, loss_total_3y: 0, building_cover: true, year_built: 2010, systems_updated_on: Date.new(2010, 6, 1),
    sprinklered: true, coast_feet: 500_000, online_pct: 10, liquor_pct: 10, has_prior_wc: true
  }.freeze

  BASE = {
    larkmoor: { line: :bop }, quillhaven: { line: :gl, class_code: "2022-238220" }, dunmarrow: { line: :gl, class_code: "2022-722410" },
    fennimoor: { line: :bop, class_code: "2022-458110" }, velloway: { line: :bop }, tarnsey: { line: :wc }
  }.freeze

  FOOD = { class_code: "2022-722511" }.freeze
  SHOP = { class_code: "2022-332710" }.freeze
  NEW_OWNER = { founded_on: Date.new(2025, 1, 1), owned_since: Date.new(2025, 1, 1) }.freeze
  THREE_YEARS = { founded_on: Date.new(2024, 3, 15), owned_since: Date.new(2024, 3, 15) }.freeze
  OLD_BUILDING = { year_built: 1980, systems_updated_on: Date.new(2015, 1, 1) }.freeze

  TABLE = [
    # carrier, change, outcome, field, reason
    [:larkmoor, {}, :accept, nil, :within_appetite],
    [:larkmoor, { line: :auto }, :not_offered, nil, :line_not_written],
    [:larkmoor, { line: :wc, state: :WY }, :not_offered, nil, :state_not_written],
    [:larkmoor, { line: :bop, state: :WY }, :accept, nil, :within_appetite],
    [:larkmoor, { class_code: "unknown" }, :needs_answer, :class_code, :class_unknown],
    [:larkmoor, { revenue: nil }, :needs_answer, :revenue, :answer_missing],
    [:larkmoor, { loss_count_3y: nil }, :needs_answer, :loss_count_3y, :answer_missing],
    [:larkmoor, { loss_total_3y: nil }, :needs_answer, :loss_total_3y, :answer_missing],
    [:larkmoor, { class_code: "2022-722410" }, :decline, nil, :class_excluded],
    [:larkmoor, { class_code: "2017-453991" }, :decline, nil, :class_excluded],
    [:larkmoor, { class_code: "2022-332710" }, :decline, nil, :class_outside_appetite],
    [:larkmoor, { loss_count_3y: 2 }, :accept, nil, :within_appetite],
    [:larkmoor, { loss_count_3y: 3 }, :decline, nil, :too_many_losses],
    [:larkmoor, { loss_total_3y: 20_000 }, :accept, nil, :within_appetite],
    [:larkmoor, { loss_total_3y: 20_001 }, :decline, nil, :losses_too_large],
    [:larkmoor, { revenue: 5_000_000 }, :accept, nil, :within_appetite],
    [:larkmoor, { revenue: 5_001_000 }, :refer, nil, :revenue_needs_review],
    [:larkmoor, { revenue: 10_000_000 }, :refer, nil, :revenue_needs_review],
    [:larkmoor, { revenue: 10_001_000 }, :decline, nil, :revenue_too_high],
    [:larkmoor, { founded_on: Date.new(2027, 3, 1), owned_since: Date.new(2027, 3, 1) }, :accept, nil, :within_appetite],
    # quirks 1, 4 and 6
    [:larkmoor, { class_code: "2017-453998" }, :accept, nil, :within_appetite],
    [:larkmoor, { line: :gl, class_code: "2022-457110" }, :accept, nil, :within_appetite],
    [:larkmoor, { line: :gl, class_code: "2017-447110" }, :accept, nil, :within_appetite],
    [:larkmoor, { revenue: 5_000_001 }, :accept, nil, :within_appetite],
    [:larkmoor, { revenue: 10_000_999 }, :refer, nil, :revenue_needs_review],

    [:quillhaven, {}, :accept, nil, :within_appetite],
    [:quillhaven, { line: :bop }, :not_offered, nil, :line_not_written],
    [:quillhaven, { line: :wc, state: :OH }, :not_offered, nil, :state_not_written],
    [:quillhaven, { state: :NY }, :not_offered, nil, :contractors_not_written_in_state],
    [:quillhaven, { state: :NY, class_code: "2022-484110" }, :accept, nil, :within_appetite],
    [:quillhaven, { founded_on: nil }, :needs_answer, :founded_on, :answer_missing],
    [:quillhaven, { **NEW_OWNER, owner_trade_years: nil }, :needs_answer, :owner_trade_years, :answer_missing],
    [:quillhaven, { owner_trade_years: nil }, :accept, nil, :within_appetite],
    [:quillhaven, { payroll: nil }, :needs_answer, :payroll, :answer_missing],
    [:quillhaven, { line: :auto, power_units: nil }, :needs_answer, :power_units, :answer_missing],
    [:quillhaven, { power_units: nil }, :accept, nil, :within_appetite],
    [:quillhaven, FOOD, :decline, nil, :class_outside_appetite],
    [:quillhaven, { class_code: "unknown" }, :decline, nil, :class_outside_appetite],
    [:quillhaven, { class_code: "2022-238160", state: :FL }, :decline, nil, :class_excluded_in_state],
    [:quillhaven, { class_code: "2022-238160" }, :accept, nil, :within_appetite],
    [:quillhaven, { **NEW_OWNER, owner_trade_years: 2 }, :decline, nil, :too_little_experience],
    [:quillhaven, { **NEW_OWNER, owner_trade_years: 3 }, :refer, nil, :recent_owner],
    [:quillhaven, { **THREE_YEARS, owner_trade_years: nil }, :accept, nil, :within_appetite],
    [:quillhaven, { **THREE_YEARS, owner_trade_years: 0 }, :accept, nil, :within_appetite],
    [:quillhaven, { payroll: 750_000 }, :accept, nil, :within_appetite],
    [:quillhaven, { payroll: 750_001 }, :refer, nil, :payroll_needs_review],
    [:quillhaven, { payroll: 2_000_000 }, :refer, nil, :payroll_needs_review],
    [:quillhaven, { payroll: 2_000_001 }, :decline, nil, :payroll_too_high],
    [:quillhaven, { line: :auto, power_units: 25 }, :accept, nil, :within_appetite],
    [:quillhaven, { line: :auto, power_units: 26 }, :decline, nil, :fleet_too_large],
    # quirk 8
    [:quillhaven, { founded_on: Date.new(1998, 4, 1), owned_since: Date.new(2026, 2, 1), owner_trade_years: 5 },
     :accept, nil, :within_appetite],
    [:quillhaven, { owned_since: nil }, :accept, nil, :within_appetite],

    [:dunmarrow, {}, :refer, nil, :surplus_lines],
    [:dunmarrow, { line: :bop }, :not_offered, nil, :line_not_written],
    [:dunmarrow, { class_code: "2017-541110" }, :decline, nil, :class_outside_appetite],
    [:dunmarrow, { class_code: "unknown" }, :refer, nil, :surplus_lines],

    [:fennimoor, {}, :accept, nil, :within_appetite],
    [:fennimoor, FOOD, :accept, nil, :within_appetite],
    [:fennimoor, SHOP, :accept, nil, :within_appetite],
    [:fennimoor, { line: :gl }, :not_offered, nil, :line_not_written],
    [:fennimoor, { state: :WY }, :not_offered, nil, :state_not_written],
    [:fennimoor, { building_cover: nil }, :needs_answer, :building_cover, :answer_missing],
    [:fennimoor, { year_built: 1980, systems_updated_on: nil }, :needs_answer, :systems_updated_on, :answer_missing],
    [:fennimoor, { year_built: 2001, systems_updated_on: nil }, :needs_answer, :systems_updated_on, :answer_missing],
    [:fennimoor, { year_built: 2002, systems_updated_on: nil }, :accept, nil, :within_appetite],
    [:fennimoor, { systems_updated_on: nil }, :accept, nil, :within_appetite],
    [:fennimoor, { coast_feet: nil }, :needs_answer, :coast_feet, :answer_missing],
    [:fennimoor, { **FOOD, liquor_pct: nil }, :needs_answer, :liquor_pct, :answer_missing],
    [:fennimoor, { class_code: "2022-713940" }, :decline, nil, :class_excluded],
    [:fennimoor, { class_code: "unknown" }, :decline, nil, :class_outside_appetite],
    [:fennimoor, OLD_BUILDING, :accept, nil, :within_appetite],
    [:fennimoor, { **OLD_BUILDING, systems_updated_on: Date.new(2012, 3, 15) }, :accept, nil, :within_appetite],
    [:fennimoor, { **OLD_BUILDING, systems_updated_on: Date.new(2011, 3, 15) }, :decline, nil, :building_not_updated],
    [:fennimoor, { coast_feet: 1_320 }, :decline, nil, :too_close_to_coast],
    [:fennimoor, { coast_feet: 1_321 }, :accept, nil, :within_appetite],
    [:fennimoor, { building_cover: false, coast_feet: nil, year_built: 1900, systems_updated_on: nil }, :accept, nil, :within_appetite],
    [:fennimoor, { **FOOD, liquor_pct: 50 }, :accept, nil, :within_appetite],
    [:fennimoor, { **FOOD, liquor_pct: 51 }, :decline, nil, :mostly_liquor],
    [:fennimoor, { **FOOD, **NEW_OWNER }, :decline, nil, :new_restaurant],
    [:fennimoor, { **FOOD, **THREE_YEARS }, :accept, nil, :within_appetite],
    [:fennimoor, { **SHOP, sprinklered: false }, :refer, nil, :not_sprinklered],
    [:fennimoor, { **SHOP, sprinklered: false, building_cover: false }, :accept, nil, :within_appetite],
    # quirks 2, 7 and 9
    [:fennimoor, { online_pct: 80 }, :accept, nil, :within_appetite],
    [:fennimoor, { class_code: "2017-454110" }, :accept, nil, :within_appetite],
    [:fennimoor, { **FOOD, founded_on: nil }, :decline, nil, :new_restaurant],
    [:fennimoor, { **SHOP, year_built: nil, sprinklered: nil }, :accept, nil, :within_appetite],

    [:velloway, {}, :accept, nil, :within_appetite],
    [:velloway, { line: :wc }, :not_offered, nil, :line_not_written],
    [:velloway, { state: :CA }, :not_offered, nil, :state_not_written],
    [:velloway, { state: :FL }, :accept, nil, :within_appetite],
    [:velloway, { state: :FL, quoted_on: Date.new(2026, 12, 1), effective_on: Date.new(2026, 12, 31) },
     :not_offered, nil, :state_not_open_yet],
    [:velloway, { revenue: nil }, :needs_answer, :revenue, :answer_missing],
    [:velloway, { employees: nil }, :needs_answer, :employees, :answer_missing],
    [:velloway, FOOD, :decline, nil, :class_outside_appetite],
    [:velloway, { class_code: "unknown" }, :decline, nil, :class_outside_appetite],
    [:velloway, { revenue: 5_000_001 }, :decline, nil, :revenue_too_high],
    [:velloway, { employees: 50 }, :accept, nil, :within_appetite],
    [:velloway, { employees: 51 }, :decline, nil, :too_many_employees],
    [:velloway, { class_code: "2022-238220", employees: 15 }, :accept, nil, :within_appetite],
    [:velloway, { class_code: "2022-238220", employees: 16 }, :decline, nil, :crew_too_large],
    # quirks 3, 5 and 12
    [:velloway, { line: :gl, class_code: "2022-513210" }, :decline, nil, :class_outside_appetite],
    [:velloway, { line: :gl, class_code: "2017-511210" }, :decline, nil, :class_outside_appetite],
    [:velloway, { revenue: 5_000_000 }, :accept, nil, :within_appetite],
    [:velloway, { state: :FL, quoted_on: Date.new(2026, 12, 15), effective_on: Date.new(2027, 1, 1) },
     :not_offered, nil, :state_not_open_yet],
    [:velloway, { state: :FL, kind: :renewal, quoted_on: Date.new(2027, 1, 10), effective_on: Date.new(2027, 2, 28) },
     :accept, nil, :within_appetite],

    [:tarnsey, {}, :accept, nil, :within_appetite],
    [:tarnsey, { line: :gl }, :not_offered, nil, :line_not_written],
    [:tarnsey, { state: :OH }, :not_offered, nil, :state_fund_only],
    [:tarnsey, { state: :WA }, :not_offered, nil, :state_fund_only],
    [:tarnsey, { payroll: nil }, :needs_answer, :payroll, :answer_missing],
    [:tarnsey, { state: :GA, employees: nil }, :needs_answer, :employees, :answer_missing],
    [:tarnsey, { employees: nil }, :accept, nil, :within_appetite],
    [:tarnsey, { has_prior_wc: nil }, :needs_answer, :has_prior_wc, :answer_missing],
    [:tarnsey, { state: :GA, employees: 3, has_prior_wc: nil }, :needs_answer, :has_prior_wc, :answer_missing],
    [:tarnsey, { class_code: "2022-484121" }, :decline, nil, :class_excluded],
    [:tarnsey, { has_prior_wc: false }, :decline, nil, :lapse_in_cover],
    [:tarnsey, { state: :GA, employees: 2, has_prior_wc: false }, :accept, nil, :voluntary_cover],
    [:tarnsey, { state: :GA, employees: 3, has_prior_wc: false }, :decline, nil, :lapse_in_cover],
    [:tarnsey, { state: :FL, employees: 3, has_prior_wc: nil }, :accept, nil, :voluntary_cover],
    [:tarnsey, { state: :FL, employees: 4, has_prior_wc: false }, :decline, nil, :lapse_in_cover],
    [:tarnsey, { state: :FL, class_code: "2022-238220", employees: 0, has_prior_wc: false }, :accept, nil, :voluntary_cover],
    [:tarnsey, { state: :FL, class_code: "2022-238220", employees: 1, has_prior_wc: false }, :decline, nil, :lapse_in_cover],
    [:tarnsey, { payroll: 5_000_000 }, :refer, nil, :payroll_needs_review],
    [:tarnsey, { payroll: 5_000_001 }, :decline, nil, :payroll_too_high],
    [:tarnsey, { payroll: 1_500_000 }, :accept, nil, :within_appetite],
    [:tarnsey, { payroll: 1_500_001 }, :refer, nil, :payroll_needs_review],
    [:tarnsey, { state: :FL, class_code: "2022-238220", employees: nil }, :needs_answer, :employees, :answer_missing],
    [:tarnsey, { class_code: "unknown" }, :refer, nil, :class_unknown],
    # quirks 10 and 11
    [:tarnsey, { state: :WY }, :accept, nil, :within_appetite],
    [:tarnsey, { state: :TX, has_prior_wc: false }, :decline, nil, :lapse_in_cover],

    # Order: not offered before questions, questions before declines, declines before referrals.
    [:quillhaven, { state: :NY, payroll: nil }, :not_offered, nil, :contractors_not_written_in_state],
    [:larkmoor, { revenue: nil, loss_count_3y: 9 }, :needs_answer, :revenue, :answer_missing],
    [:larkmoor, { revenue: 6_000_000, loss_count_3y: 9 }, :decline, nil, :too_many_losses],
    [:tarnsey, { class_code: "unknown", payroll: 6_000_000 }, :decline, nil, :payroll_too_high]
  ].freeze

  SERVICE = AppetiteSupport.evaluator(1)

  TABLE.each_with_index do |(carrier, change, outcome, field, reason), index|
    define_method(format("test_%03d_%s_%s_%s", index, carrier, outcome, reason)) do
      facts = Appetite::Facts.derive({ carrier: carrier, **CLEAN, **BASE.fetch(carrier), **change })
      expected = { outcome: outcome, field: field, reason: reason }

      assert_equal expected, Appetite::Legacy.decide(facts), "legacy, #{change}"
      assert_equal expected, SERVICE.decide(facts), "version 1, #{change}"
    end
  end

  def test_the_table_reaches_every_answer_of_every_carrier
    written = JSON.parse(File.read(File.join(AppetiteSupport::RULEBOOKS, "v01.json")))["carriers"].flat_map do |carrier, rules|
      rules.map { |rule| [carrier.to_sym, *rule["then"].values_at("outcome", "field", "reason").map { |name| name&.to_sym }] }
    end

    assert_empty written.uniq - TABLE.map { |carrier, _, *answer| [carrier, *answer] }
  end
end
