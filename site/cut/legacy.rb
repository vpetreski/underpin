# frozen_string_literal: true

# Cut out of monolith/packs/appetite/app/public/appetite/legacy.rb by site/cut/cut.rb. Do not edit.

require "date"
require "set"

module Appetite
  module Legacy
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
    SMOKE_SHOP = "459991"
    VELLOWAY_CLASSES = Set[
      "541110", "541211", "541511", "541611", "511210",
      "449210", "455219", "456110", "458110", "459999",
      "238210", "238220", "238320"
    ].freeze
    VELLOWAY_FLORIDA_FROM = Date.new(2027, 1, 1).jd
    WC_STATE_FUND = Set[:ND, :OH, :WA, :WY].freeze

    class << self
      def decide(facts)
        case facts.carrier
        when :larkmoor then larkmoor(facts)
        when :velloway then velloway(facts)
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
