# frozen_string_literal: true

require "date"
require_relative "rules"

# Businesses that ask for insurance, invented from a seed. Many stand near a limit, some have not answered everything,
# and the lines and trades are those that the six carriers care about.
class Applicants
  FIELDS = Appetite::Fields
  TRADES = %w[
    2022-722511 2022-722513 2017-722515 2022-445110 2017-445310 2022-458110 2017-448120 2022-812112 2022-311811 2022-541110 2022-541511 2017-541211
    2022-238220 2022-238210 2017-236118 2022-238160 2022-561730 2022-484110 2017-484121 2022-492110 2022-332710 2017-337110 2022-713940 2022-457110
    2017-453998 2017-453998 2017-454110 2022-513210 2022-459991 2022-722410
  ].freeze
  LINES = %w[bop bop gl gl wc auto].freeze

  def initialize(seed)
    @seed = seed
  end

  # The same number is always the same business, whatever order the threads come in.
  def [](number)
    random = Random.new(@seed + number)
    near = ->(usual, *limits) { random.rand < 0.35 ? limits.sample(random:) + random.rand(-1..1) : random.rand(usual) }
    starts = today + random.rand(2..60)
    founded = starts - random.rand(200..9_000)
    built = random.rand(1960..2020)
    applicant = {
      line: LINES.sample(random:), state: FIELDS::STATES.sample(random:).to_s, class_code: random.rand < 0.85 ? TRADES.sample(random:) : FIELDS::CLASS_CODES.sample(random:),
      kind: random.rand < 0.75 ? "new_business" : "renewal", effective_on: starts,
      revenue: near.(50_000..4_000_000, 5_000_000, 5_000_999, 10_000_999), payroll: near.(20_000..700_000, 750_000, 1_500_000, 2_000_000, 5_000_000),
      employees: near.(1..14, 3, 4, 15, 50), power_units: near.(1..20, 25), founded_on: founded, owned_since: founded + random.rand(0..1) * random.rand(0..200),
      owner_trade_years: near.(1..30, 3), loss_count_3y: random.rand < 0.85 ? random.rand(0..1) : random.rand(2..4), loss_total_3y: random.rand < 0.8 ? 0 : near.(500..19_000, 20_000),
      building_cover: random.rand < 0.5, year_built: built, systems_updated_on: Date.new(random.rand(built..2025), 7, 1), sprinklered: random.rand < 0.7,
      coast_feet: near.(2_000..500_000, 1_320), online_pct: random.rand(0..100), liquor_pct: near.(0..40, 50), has_prior_wc: random.rand < 0.8
    }
    forget(applicant, random)
  end

  def today = Time.now.utc.to_date

  private

  # Every fifth business leaves something open.
  def forget(applicant, random)
    return applicant if random.rand < 0.8

    open = FIELDS::OPTIONAL.keys & applicant.keys | %i[founded_on year_built]
    applicant.merge(open.sample(random.rand(1..3), random:).to_h { |field| [field, nil] })
  end
end
