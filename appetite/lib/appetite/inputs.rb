# frozen_string_literal: true

module Appetite
  # The facts as they arrive in a request. Strings become symbols where the rules compare symbols; nothing is
  # computed and nothing is filled in. A request outside the declared domain is refused: nothing was proved there.
  class Inputs < Data.define(
    :carrier, :line, :state, :class_code, :kind, :quoted_on, :effective_on,
    :revenue, :payroll, :employees, :power_units, :years_in_business, :years_owned, :owner_trade_years,
    :loss_count_3y, :loss_total_3y, :building_cover, :building_age, :systems_age, :sprinklered,
    :coast_feet, :online_pct, :liquor_pct, :has_prior_wc
  )
    NAMES = {
      carrier: %w[larkmoor quillhaven dunmarrow fennimoor velloway tarnsey],
      line: %w[bop gl wc auto],
      state: %w[CA FL GA IL NY OH PA TX WA WY],
      kind: %w[new_business renewal]
    }.freeze
    NUMBERS = {
      quoted_on: 2_451_545..2_488_069, effective_on: 2_451_545..2_488_069,
      revenue: 0..1_000_000_000, payroll: 0..1_000_000_000,
      employees: 0..100_000, power_units: 0..100_000,
      years_in_business: 0..500, years_owned: 0..500, owner_trade_years: 0..80,
      loss_count_3y: 0..100_000, loss_total_3y: 0..1_000_000_000,
      building_age: 0..500, systems_age: 0..500,
      coast_feet: 0..50_000_000, online_pct: 0..100, liquor_pct: 0..100
    }.freeze
    BOOLEANS = %i[building_cover sprinklered has_prior_wc].freeze
    REQUIRED = %i[carrier line state class_code kind quoted_on effective_on].freeze
    # The first may not be larger than the second.
    ORDERED = [%i[quoted_on effective_on], %i[years_owned years_in_business], %i[systems_age building_age]].freeze

    # Lists the fields that are wrong, never their values.
    class Invalid < StandardError
      attr_reader :problems

      def initialize(problems)
        @problems = problems
        super("facts are not valid")
      end
    end

    def [](field) = public_send(field)

    # Every field has to be there. A missing answer is null: a field that is not sent at all is a mistake of the
    # sender and may not look like a question for the applicant.
    def self.parse(given, class_codes:)
      raise Invalid.new({ "facts" => "is not an object" }) unless given.is_a?(Hash)

      unknown = given.keys - members.map(&:to_s)
      problems = unknown.empty? ? {} : { "facts" => "has #{unknown.size} undeclared field(s)" }
      members.each do |field|
        problem = problem_with(field, given, class_codes)
        problems[field.to_s] = problem if problem
      end
      ORDERED.each do |small, large|
        next if problems.key?(small.to_s) || problems.key?(large.to_s)

        low, high = given.values_at(small.to_s, large.to_s)
        problems[small.to_s] = "is larger than #{large}" if low && high && low > high
      end
      raise Invalid.new(problems) unless problems.empty?

      new(**members.to_h { |field| [field, NAMES.key?(field) ? given[field.to_s].to_sym : given[field.to_s]] })
    end

    def self.problem_with(field, given, class_codes)
      return "is not sent" unless given.key?(field.to_s)

      value = given[field.to_s]
      return (REQUIRED.include?(field) ? "is missing" : nil) if value.nil?

      inside =
        if field == :class_code then class_codes.include?(value)
        elsif NAMES.key?(field) then NAMES[field].include?(value)
        elsif BOOLEANS.include?(field) then value == true || value == false
        else value.is_a?(Integer) && NUMBERS.fetch(field).cover?(value)
        end
      "is outside the declared domain" unless inside
    end
    private_class_method :problem_with
  end
end
