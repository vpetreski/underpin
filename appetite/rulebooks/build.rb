# frozen_string_literal: true

# Writes rulebooks/v01.json to v13.json and history.json. Run it after a change here; a test compares the files.
#
# Version 1 says what the old code does, its twelve mistakes included. Every later version is the one before it
# with one mistake repaired. A published file never changes: a new rule is a new version.

require "json"
require_relative "../lib/appetite/evaluator"

module RulebookHistory
  CURRENT = %w[
    236118 236220 238160 238210 238220 238320 561730 561720 811111 811121 812112 484110 484121 492110
    722511 722513 722515 722410 722330 311811 445110 445131 445320 449210 455219 456110 457110 458110 459991 459999
    541110 541211 541511 541611 513210 516210 713940 624410 332710 337110
  ].freeze
  NEW_IN_2022 = %w[445131 445320 449210 455219 456110 457110 458110 459991 459999 513210 516210].freeze
  # Each 2017 code with what it became. The four that were split keep only one part in version 1.
  FROM_2017 = {
    "445120" => "445131", "445310" => "445320", "443141" => "449210", "443142" => "449210", "452319" => "455219",
    "446110" => "456110", "447110" => "457110", "448110" => "458110", "448120" => "458110", "448130" => "458110",
    "448140" => "458110", "448150" => "458110", "448190" => "458110", "453991" => "459991", "453998" => "459999",
    "454110" => "459999", "511210" => "513210", "515111" => "516210", "515120" => "516210", "515210" => "516210",
    "519110" => "516210", "519130" => "516210"
  }.freeze
  # "other" is a 2022 code that exists and is not one of our forty classes.
  SPLIT = {
    "2017-453998" => %w[455219 459991 459999],
    "2017-454110" => %w[445131 445320 449210 455219 456110 458110 459991 459999 other],
    "2017-515120" => %w[516210 other],
    "2017-519130" => %w[516210 other]
  }.freeze

  sector = ->(*starts) { CURRENT.select { |code| code.start_with?(*starts) } }
  CONTRACTORS = sector.("23")
  SHOPS = ["311811", *sector.("44", "45")].freeze
  OFFICES = sector.("54")
  RESTAURANTS = %w[722511 722513 722515].freeze
  MANUFACTURERS = %w[332710 337110].freeze
  VELLOWAY = [*OFFICES, "449210", "455219", "456110", "458110", "459999", "238210", "238220", "238320"].freeze

  module_function

  def on(field, **comparison) = { "field" => field.to_s, comparison.keys.first.to_s => comparison.values.first }
  def rule(conditions, outcome, reason, field = nil)
    { "when" => conditions,
      "then" => { "outcome" => outcome.to_s, "field" => field&.to_s, "reason" => reason.to_s } }
  end

  def accept(*conditions, reason: :within_appetite) = rule(conditions, :accept, reason)
  def refer(reason, *conditions) = rule(conditions, :refer, reason)
  def decline(reason, *conditions) = rule(conditions, :decline, reason)
  def not_offered(reason, *conditions) = rule(conditions, :not_offered, reason)
  def ask(field, *conditions, reason: :answer_missing) = rule(conditions, :needs_answer, reason, field)
  def ask_if_missing(field, *conditions) = ask(field, *conditions, on(field, missing: true))

  # `fixed` is a set of quirk numbers. Each place that knows a number is one mistake and its repair.
  def larkmoor(fixed)
    limit = fixed.include?(6) ? 0 : 999
    excluded = %w[722410 459991]
    excluded += ["457110"] if fixed.include?(4)
    [
      not_offered(:line_not_written, on(:line, not_in: %w[bop gl wc])),
      not_offered(:state_not_written, on(:line, in: ["wc"]), on(:state, in: %w[OH WA WY])),
      ask(:class_code, on(:class, in: ["unknown"]), reason: :class_unknown),
      ask_if_missing(:revenue),
      ask_if_missing(:loss_count_3y),
      ask_if_missing(:loss_total_3y),
      decline(:class_excluded, on(:class, in: excluded)),
      decline(:class_outside_appetite, on(:class, not_in: [*SHOPS, *CURRENT.grep(/\A72/), *OFFICES, "812112"])),
      decline(:too_many_losses, on(:loss_count_3y, above: 2)),
      decline(:losses_too_large, on(:loss_total_3y, above: 20_000)),
      decline(:revenue_too_high, on(:revenue, above: 10_000_000 + limit)),
      refer(:revenue_needs_review, on(:revenue, above: 5_000_000 + limit)),
      accept
    ]
  end

  def quillhaven(fixed)
    years, question = fixed.include?(8) ? %i[years_owned owned_since] : %i[years_in_business founded_on]
    recent = on(years, below: 3)
    auto = on(:line, in: ["auto"])
    [
      not_offered(:line_not_written, on(:line, not_in: %w[gl auto wc])),
      not_offered(:state_not_written, on(:line, in: ["wc"]), on(:state, in: %w[OH WA WY])),
      not_offered(:contractors_not_written_in_state,
                  on(:line, in: ["gl"]), on(:class, in: CONTRACTORS), on(:state, in: ["NY"])),
      ask(question, on(years, missing: true)),
      ask_if_missing(:owner_trade_years, recent),
      ask_if_missing(:payroll),
      ask_if_missing(:power_units, auto),
      decline(:class_outside_appetite, on(:class, not_in: [*CONTRACTORS, "561730", "484110", "484121", "492110"])),
      decline(:class_excluded_in_state, on(:class, in: ["238160"]), on(:state, in: ["FL"])),
      decline(:too_little_experience, recent, on(:owner_trade_years, below: 3)),
      decline(:payroll_too_high, on(:payroll, above: 2_000_000)),
      decline(:fleet_too_large, auto, on(:power_units, above: 25)),
      refer(:recent_owner, recent),
      refer(:payroll_needs_review, on(:payroll, above: 750_000)),
      accept
    ]
  end

  def dunmarrow(_fixed)
    [
      not_offered(:line_not_written, on(:line, not_in: ["gl"])),
      decline(:class_outside_appetite, on(:class, in: OFFICES)),
      refer(:surplus_lines)
    ]
  end

  def fennimoor(fixed)
    insured = on(:building_cover, is: true)
    old = on(:building_age, above: 25)
    restaurant = on(:class, in: RESTAURANTS)
    manufacturer = on(:class, in: MANUFACTURERS)
    shop = on(:class, in: SHOPS)
    years = :years_in_business
    [
      not_offered(:line_not_written, on(:line, not_in: ["bop"])),
      not_offered(:state_not_written, on(:state, in: ["WY"])),
      ask_if_missing(:building_cover),
      (ask(:year_built, insured, on(:building_age, missing: true)) if fixed.include?(9)),
      ask(:systems_updated_on, insured, old, on(:systems_age, missing: true)),
      ask_if_missing(:coast_feet, insured),
      (ask_if_missing(:sprinklered, insured, manufacturer) if fixed.include?(9)),
      ask_if_missing(:liquor_pct, restaurant),
      (ask(:founded_on, restaurant, on(years, missing: true)) if fixed.include?(7)),
      (ask_if_missing(:online_pct, shop) if fixed.include?(2)),
      decline(:class_excluded, on(:class, in: ["713940"])),
      decline(:class_outside_appetite, on(:class, not_in: [*RESTAURANTS, *MANUFACTURERS, *SHOPS])),
      decline(:building_not_updated, insured, old, on(:systems_age, above: 15)),
      decline(:too_close_to_coast, insured, on(:coast_feet, at_most: 1_320)),
      decline(:mostly_liquor, restaurant, on(:liquor_pct, above: 50)),
      (decline(:new_restaurant, restaurant, on(years, missing: true)) unless fixed.include?(7)),
      decline(:new_restaurant, restaurant, on(years, below: 3)),
      refer(:not_sprinklered, insured, manufacturer, on(:sprinklered, is: false)),
      (refer(:mostly_online, shop, on(:online_pct, above: 50)) if fixed.include?(2)),
      accept
    ].compact
  end

  def velloway(fixed)
    florida = on(:state, in: ["FL"])
    not_open =
      if fixed.include?(12)
        [
          not_offered(:state_not_open_yet, florida, on(:effective_on, before: "2027-01-01")),
          not_offered(:state_not_open_yet, florida, on(:kind, in: ["renewal"]), on(:effective_on, before: "2027-03-01"))
        ]
      else
        [not_offered(:state_not_open_yet, florida, on(:quoted_on, before: "2027-01-01"))]
      end
    [
      not_offered(:line_not_written, on(:line, not_in: %w[bop gl])),
      not_offered(:state_not_written, on(:state, in: ["CA"])),
      *not_open,
      ask_if_missing(:revenue),
      ask_if_missing(:employees),
      decline(:class_outside_appetite, on(:class, not_in: fixed.include?(3) ? [*VELLOWAY, "513210"] : VELLOWAY)),
      decline(:revenue_too_high, fixed.include?(5) ? on(:revenue, at_least: 5_000_000) : on(:revenue, above: 5_000_000)),
      decline(:too_many_employees, on(:employees, above: 50)),
      decline(:crew_too_large, on(:class, in: CONTRACTORS), on(:employees, above: 15)),
      accept
    ]
  end

  def tarnsey(fixed)
    no_cover = on(:has_prior_wc, is: false)
    # Where cover was a duty, having had none is a lapse. Florida and Georgia count heads first.
    duty = [
      [on(:state, not_in: fixed.include?(11) ? %w[FL GA TX] : %w[FL GA])],
      [on(:state, in: ["GA"]), on(:employees, at_least: 3)],
      [on(:state, in: ["FL"]), on(:class, in: CONTRACTORS), on(:employees, at_least: 1)],
      [on(:state, in: ["FL"]), on(:employees, at_least: 4)]
    ]
    voluntary = [
      [on(:state, in: ["GA"]), on(:employees, below: 3)],
      [on(:state, in: ["FL"]), on(:class, in: CONTRACTORS), on(:employees, below: 1)],
      [on(:state, in: ["FL"]), on(:class, not_in: CONTRACTORS), on(:employees, below: 4)]
    ]
    [
      not_offered(:line_not_written, on(:line, not_in: ["wc"])),
      not_offered(:state_fund_only, on(:state, in: %w[OH WA])),
      ask_if_missing(:payroll),
      ask_if_missing(:employees, on(:state, in: %w[FL GA])),
      *duty.map { |conditions| ask_if_missing(:has_prior_wc, *conditions) },
      decline(:class_excluded, on(:class, in: %w[238160 484121])),
      *duty.map { |conditions| decline(:lapse_in_cover, *conditions, no_cover) },
      decline(:payroll_too_high, on(:payroll, above: 5_000_000)),
      refer(:class_unknown, on(:class, in: ["unknown"])),
      (refer(:mostly_state_fund, on(:state, in: ["WY"])) if fixed.include?(10)),
      refer(:payroll_needs_review, on(:payroll, above: 1_500_000)),
      *voluntary.map { |conditions| accept(*conditions, reason: :voluntary_cover) },
      accept
    ].compact
  end

  def classes(fixed)
    current = CURRENT.to_h { |code| ["2022-#{code}", [code]] }
    unchanged = (CURRENT - NEW_IN_2022).to_h { |code| ["2017-#{code}", [code]] }
    changed = FROM_2017.to_h { |old, new| ["2017-#{old}", [new]] }
    all = { **current, **unchanged, **changed, "unknown" => ["unknown"] }
    fixed.include?(1) ? all.merge(SPLIT) : all
  end

  def document(version)
    fixed = (1...version).to_a
    carriers = %w[larkmoor quillhaven dunmarrow fennimoor velloway tarnsey]
    { "version" => version, "classes" => classes(fixed), "carriers" => carriers.to_h { |name| [name, send(name, fixed)] } }
  end

  # An applicant that gets the best answer from each carrier. A witness changes as little of it as it can.
  CLEAN = {
    "state" => "IL", "class_code" => "2022-541110", "kind" => "new_business",
    "quoted_on" => "2027-02-01", "effective_on" => "2027-03-15",
    "revenue" => 800_000, "payroll" => 300_000, "employees" => 8, "power_units" => 2,
    "founded_on" => "2012-05-01", "owned_since" => "2012-05-01", "owner_trade_years" => 15,
    "loss_count_3y" => 0, "loss_total_3y" => 0,
    "building_cover" => true, "year_built" => 2010, "systems_updated_on" => "2010-06-01", "sprinklered" => true,
    "coast_feet" => 500_000, "online_pct" => 10, "liquor_pct" => 10, "has_prior_wc" => true
  }.freeze

  CHANGES = [
    ["A split 2017 class code stood for one of its parts; now the applicant is asked which one it is.",
     { "carrier" => "larkmoor", "line" => "bop", "class_code" => "2017-453998" }],
    ["An internet seller was recognised by an old class code that is translated before the test; now by its share of online sales.",
     { "carrier" => "fennimoor", "line" => "bop", "class_code" => "2022-458110", "online_pct" => 80 }],
    ["The class list still held the 2017 code of software publishers; now it holds the 2022 code.",
     { "carrier" => "velloway", "line" => "gl", "class_code" => "2022-513210" }],
    ["Gas stations were excluded by the start of their 2017 code; now by their 2022 code.",
     { "carrier" => "larkmoor", "line" => "gl", "class_code" => "2022-457110" }],
    ["Revenue of exactly 5,000,000 passed; the limit is below 5,000,000.",
     { "carrier" => "velloway", "line" => "bop", "revenue" => 5_000_000 }],
    ["Revenue was cut to whole thousands before the test; now whole dollars are compared.",
     { "carrier" => "larkmoor", "line" => "bop", "revenue" => 5_000_001 }],
    ["A restaurant that did not say when it was founded counted as new; now it is asked.",
     { "carrier" => "fennimoor", "line" => "bop", "class_code" => "2022-722511", "founded_on" => nil }],
    ["Years were counted from the founding of the business; now from the day the present owner took it over.",
     { "carrier" => "quillhaven", "line" => "gl", "class_code" => "2022-238220", "founded_on" => "1998-04-01",
       "owned_since" => "2026-02-01", "owner_trade_years" => 5 }],
    ["Unknown sprinklers and an unknown building year passed; now both are asked for when the building is insured.",
     { "carrier" => "fennimoor", "line" => "bop", "class_code" => "2022-332710", "year_built" => nil,
       "sprinklered" => nil }],
    ["Wyoming was not on the list of state-fund states and passed; now an underwriter looks at it.",
     { "carrier" => "tarnsey", "line" => "wc", "state" => "WY" }],
    ["Having had no workers' compensation counted as a lapse in Texas too, where most employers may go without.",
     { "carrier" => "tarnsey", "line" => "wc", "state" => "TX", "has_prior_wc" => false }],
    ["The opening of Florida was tested with the day of the quote; now with the day the policy starts, and by kind.",
     { "carrier" => "velloway", "line" => "bop", "state" => "FL", "quoted_on" => "2026-12-15", "effective_on" => "2027-01-01" }]
  ].freeze

  def files
    books = (1..CHANGES.size + 1).to_h { |version| [format("v%02d.json", version), Appetite::Rulebook.canonical(document(version))] }
    history = books.values.each_with_index.map do |bytes, index|
      entry = { "version" => index + 1, "id" => Digest::SHA256.hexdigest(bytes) }
      next entry.merge("reason" => "What the old code does, its twelve mistakes included.") if index.zero?

      reason, difference = CHANGES[index - 1]
      entry.merge("quirk" => index, "reason" => reason, "witness" => { **CLEAN, **difference })
    end
    { **books, "history.json" => "#{JSON.pretty_generate(history)}\n" }
  end
end

if $PROGRAM_NAME == __FILE__
  RulebookHistory.files.each { |name, bytes| File.binwrite(File.join(__dir__, name), bytes) }
end
