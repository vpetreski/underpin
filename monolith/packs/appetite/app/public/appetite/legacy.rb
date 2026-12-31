# frozen_string_literal: true

require "date"
require "set"

module Appetite
  # Does this carrier want this applicant?
  #
  # Written for this repository to behave like a method that grew for ten years inside a monolith. Twelve of its
  # answers are wrong. docs/insurance.md lists them; nothing here marks them, because nothing would. It is traced
  # as it stands and is not repaired: the service first gives the same answers, then each one is fixed there.
  #
  # Order inside every carrier: not offered, questions, declines, referrals, accept.
  module Legacy
    # NAICS 2017 to 2022. Codes that are not here did not change.
    CROSSWALK = {
      "445120" => "445131",
      "445310" => "445320",
      "443141" => "449210",
      "443142" => "449210",
      "452319" => "455219",
      "446110" => "456110",
      "447110" => "457110",
      "448110" => "458110",
      "448120" => "458110",
      "448130" => "458110",
      "448140" => "458110",
      "448150" => "458110",
      "448190" => "458110",
      "453991" => "459991",
      "453998" => "459999",
      "454110" => "459999",
      "511210" => "513210",
      "515111" => "516210",
      "515120" => "516210",
      "515210" => "516210",
      "519110" => "516210",
      "519130" => "516210"
    }.freeze

    CONSTRUCTION = "23"
    FOOD_SERVICE = "72"
    RETAIL = %w[44 45].freeze
    PROFESSIONAL = "54"

    BAR = "722410"
    BAKERY = "311811"
    SALON = "812112"
    ROOFER = "238160"
    LONG_HAUL = "484121"
    SMOKE_SHOP = "459991"
    LANDSCAPER = "561730"
    GYM = "713940"
    INTERNET_SELLER = "454110"

    TRUCKING = Set["484110", "484121", "492110"].freeze
    RESTAURANTS = Set["722511", "722513", "722515"].freeze
    SMALL_MANUFACTURERS = Set["332710", "337110"].freeze

    VELLOWAY_CLASSES = Set[
      "541110", "541211", "541511", "541611", "511210",
      "449210", "455219", "456110", "458110", "459999",
      "238210", "238220", "238320"
    ].freeze
    VELLOWAY_FLORIDA_FROM = Date.new(2027, 1, 1).jd

    # States where workers' compensation comes from a state fund.
    WC_STATE_FUND = Set[:ND, :OH, :WA, :WY].freeze
    TARNSEY_STATE_FUND = %w[ND OH WA WV].map(&:to_sym).freeze

    class << self
      def decide(facts)
        case facts.carrier
        when :larkmoor then larkmoor(facts)
        when :quillhaven then quillhaven(facts)
        when :dunmarrow then dunmarrow(facts)
        when :fennimoor then fennimoor(facts)
        when :velloway then velloway(facts)
        when :tarnsey then tarnsey(facts)
        else raise ArgumentError, "no such carrier"
        end
      end

      private

      # Food, shops, salons and offices. New ventures are welcome, so nobody asks for years.
      def larkmoor(facts)
        return not_offered(:line_not_written) if facts.line == :auto
        return not_offered(:state_not_written) if facts.line == :wc && WC_STATE_FUND.include?(facts.state)

        code = naics(facts.class_code)
        return ask(:class_code, :class_unknown) if code == "unknown"
        return ask(:revenue) if facts.revenue.nil?
        return ask(:loss_count_3y) if facts.loss_count_3y.nil?
        return ask(:loss_total_3y) if facts.loss_total_3y.nil?

        return decline(:class_excluded) if code == BAR || code == SMOKE_SHOP
        return decline(:class_excluded) if code.start_with?("447") # gas stations
        return decline(:class_outside_appetite) unless larkmoor_class?(code)
        return decline(:too_many_losses) if facts.loss_count_3y > 2
        return decline(:losses_too_large) if facts.loss_total_3y > 20_000

        revenue_in_thousands = facts.revenue / 1_000
        return decline(:revenue_too_high) if revenue_in_thousands > 10_000
        return refer(:revenue_needs_review) if revenue_in_thousands > 5_000

        accept
      end

      def larkmoor_class?(code)
        return true if code == BAKERY || code == SALON

        code.start_with?(FOOD_SERVICE, PROFESSIONAL, *RETAIL)
      end

      # Contractors and trucking. Experience counts more than size.
      def quillhaven(facts)
        return not_offered(:line_not_written) if facts.line == :bop
        return not_offered(:state_not_written) if facts.line == :wc && WC_STATE_FUND.include?(facts.state)

        code = naics(facts.class_code)
        if facts.line == :gl && code.start_with?(CONSTRUCTION) && facts.state == :NY
          return not_offered(:contractors_not_written_in_state)
        end

        years = facts.years_in_business
        return ask(:founded_on) if years.nil?
        return ask(:owner_trade_years) if years < 3 && facts.owner_trade_years.nil?
        return ask(:payroll) if facts.payroll.nil?
        return ask(:power_units) if facts.line == :auto && facts.power_units.nil?

        return decline(:class_outside_appetite) unless quillhaven_class?(code)
        return decline(:class_excluded_in_state) if code == ROOFER && facts.state == :FL
        return decline(:too_little_experience) if years < 3 && facts.owner_trade_years < 3
        return decline(:payroll_too_high) if facts.payroll > 2_000_000
        return decline(:fleet_too_large) if facts.line == :auto && facts.power_units > 25

        return refer(:recent_owner) if years < 3
        return refer(:payroll_needs_review) if facts.payroll > 750_000

        accept
      end

      def quillhaven_class?(code)
        code.start_with?(CONSTRUCTION) || code == LANDSCAPER || TRUCKING.include?(code)
      end

      # Surplus lines. An underwriter reads everything the standard market did not want.
      def dunmarrow(facts)
        return not_offered(:line_not_written) unless facts.line == :gl
        return decline(:class_outside_appetite) if naics(facts.class_code).start_with?(PROFESSIONAL)

        refer(:surplus_lines)
      end

      # Restaurants, shops and small manufacturers, mostly for the building they are in.
      def fennimoor(facts)
        return not_offered(:line_not_written) unless facts.line == :bop
        return not_offered(:state_not_written) if facts.state == :WY

        code = naics(facts.class_code)
        restaurant = RESTAURANTS.include?(code)
        manufacturer = SMALL_MANUFACTURERS.include?(code)

        return ask(:building_cover) if facts.building_cover.nil?
        if facts.building_cover
          old = !facts.building_age.nil? && facts.building_age > 25
          return ask(:systems_updated_on) if old && facts.systems_age.nil?
          return ask(:coast_feet) if facts.coast_feet.nil?
        end
        return ask(:liquor_pct) if restaurant && facts.liquor_pct.nil?

        return decline(:class_excluded) if code == GYM
        return decline(:class_outside_appetite) unless restaurant || manufacturer || fennimoor_shop?(code)
        if facts.building_cover
          return decline(:building_not_updated) if old && facts.systems_age > 15
          return decline(:too_close_to_coast) if facts.coast_feet <= 1_320
        end
        return decline(:mostly_liquor) if restaurant && facts.liquor_pct > 50
        return decline(:new_restaurant) if restaurant && facts.years_in_business.to_i < 3

        return refer(:not_sprinklered) if manufacturer && facts.building_cover && facts.sprinklered == false
        return refer(:mostly_online) if code == INTERNET_SELLER

        accept
      end

      # A retail bakery has a manufacturing code and sells like a shop.
      def fennimoor_shop?(code)
        code == BAKERY || code.start_with?(*RETAIL)
      end

      # Offices, tech, clean retail and a few inside trades. Yes or no, never a referral.
      def velloway(facts)
        return not_offered(:line_not_written) unless facts.line == :bop || facts.line == :gl
        return not_offered(:state_not_written) if facts.state == :CA
        return not_offered(:state_not_open_yet) if facts.state == :FL && facts.quoted_on < VELLOWAY_FLORIDA_FROM

        return ask(:revenue) if facts.revenue.nil?
        return ask(:employees) if facts.employees.nil?

        code = naics(facts.class_code)
        return decline(:class_outside_appetite) unless VELLOWAY_CLASSES.include?(code)
        return decline(:revenue_too_high) unless facts.revenue <= 5_000_000
        return decline(:too_many_employees) if facts.employees > 50
        return decline(:crew_too_large) if code.start_with?(CONSTRUCTION) && facts.employees > 15

        accept
      end

      # Workers' compensation only.
      def tarnsey(facts)
        return not_offered(:line_not_written) unless facts.line == :wc
        return not_offered(:state_fund_only) if TARNSEY_STATE_FUND.include?(facts.state)

        code = naics(facts.class_code)
        return ask(:payroll) if facts.payroll.nil?

        required_from = tarnsey_headcount(facts.state, code)
        return ask(:employees) if required_from > 0 && facts.employees.nil?

        voluntary = required_from > 0 && facts.employees < required_from
        return ask(:has_prior_wc) if !voluntary && facts.has_prior_wc.nil?

        return decline(:class_excluded) if code == ROOFER || code == LONG_HAUL
        return decline(:lapse_in_cover) if !voluntary && !facts.has_prior_wc
        return decline(:payroll_too_high) if facts.payroll > 5_000_000

        return refer(:class_unknown) if code == "unknown"
        return refer(:payroll_needs_review) if facts.payroll > 1_500_000
        return accept(:voluntary_cover) if voluntary

        accept
      end

      # From how many employees the law asks for cover. 0: we do not look at the headcount.
      # Whoever is below it had no duty to buy cover, so having had none is not a lapse.
      def tarnsey_headcount(state, code)
        return 3 if state == :GA
        return 0 unless state == :FL

        code.start_with?(CONSTRUCTION) ? 1 : 4
      end

      # The class as a 2022 code, or "unknown".
      def naics(class_code)
        edition, code = class_code.split("-")
        return edition if code.nil?
        return code unless edition == "2017"

        CROSSWALK.fetch(code, code)
      end

      def accept(reason = :within_appetite) = answer(:accept, nil, reason)
      def refer(reason) = answer(:refer, nil, reason)
      def decline(reason) = answer(:decline, nil, reason)
      def not_offered(reason) = answer(:not_offered, nil, reason)
      def ask(field, reason = :answer_missing) = answer(:needs_answer, field, reason)

      def answer(outcome, field, reason)
        { outcome: outcome, field: field, reason: reason }
      end
    end
  end
end
