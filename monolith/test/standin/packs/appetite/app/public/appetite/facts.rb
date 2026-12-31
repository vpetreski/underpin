# frozen_string_literal: true

module Appetite
  # The least of the derivation that the monolith's own tests need. See test/standin/README.md.
  Facts = Data.define(:carrier, :line, :state, :class_code, :kind, :quoted_on, :effective_on, :revenue, :payroll, :employees, :power_units,
                      :years_in_business, :years_owned, :owner_trade_years, :loss_count_3y, :loss_total_3y, :building_cover, :building_age,
                      :systems_age, :sprinklered, :coast_feet, :online_pct, :liquor_pct, :has_prior_wc)

  class Facts
    class Invalid < ArgumentError
      attr_reader :field

      def initialize(field, problem)
        @field = field
        super("#{field} #{problem}")
      end
    end

    def self.derive(applicant)
      starts, quoted = applicant.values_at(:effective_on, :quoted_on)
      raise Invalid.new(:quoted_on, "is after effective_on") if quoted > starts
      raise Invalid.new(:owned_since, "is before founded_on") if applicant[:founded_on] && applicant[:owned_since] && applicant[:owned_since] < applicant[:founded_on]
      raise Invalid.new(:revenue, "is outside the declared domain") unless applicant[:revenue].nil? || (0..1_000_000_000).cover?(applicant[:revenue])

      years = ->(day) { day && starts.year - day.year }
      new(**members.to_h { |name| [name, applicant[name]] }, quoted_on: quoted.jd, effective_on: starts.jd, years_in_business: years.(applicant[:founded_on]),
          years_owned: years.(applicant[:owned_since]), building_age: applicant[:year_built] && starts.year - applicant[:year_built],
          systems_age: years.(applicant[:systems_updated_on]))
    end
  end
end
