# frozen_string_literal: true

require "date"
require_relative "fields"

module Appetite
  # What a carrier's rules may look at: the applicant with every date turned into whole years or a day number.
  # Ages are counted to the day the policy starts, never to today.
  class Facts < Data.define(*Fields::DOMAIN.keys)
    def [](field) = public_send(field)

    # Which answer an age comes from.
    ANSWER_BEHIND = { years_in_business: :founded_on, years_owned: :owned_since, building_age: :year_built, systems_age: :systems_updated_on }.freeze

    # The applicant contradicts itself or is outside the declared domain. Names the field, never the value.
    class Invalid < ArgumentError
      attr_reader :field

      def initialize(field, problem)
        @field = field
        super("#{field} #{problem}")
      end
    end

    class << self
      def derive(applicant)
        starts = date(applicant, :effective_on)
        quoted = date(applicant, :quoted_on)
        raise Invalid.new(:effective_on, "is missing") if starts.nil?
        raise Invalid.new(:quoted_on, "is missing") if quoted.nil?
        raise Invalid.new(:quoted_on, "is after effective_on") if quoted > starts

        given = Fields::DOMAIN.keys.to_h { |field| [field, applicant[field]] }
        checked(given.merge(ages(applicant, starts), class_code: known_class(applicant[:class_code]),
                            quoted_on: quoted.jd, effective_on: starts.jd))
      end

      # Whole years from one date to another. Someone who starts on 29 February has the anniversary on 1 March
      # in a year without a leap day.
      def whole_years(from, to)
        before_anniversary = ([to.month, to.day] <=> [from.month, from.day]).negative?
        to.year - from.year - (before_anniversary ? 1 : 0)
      end

      private

      def ages(applicant, starts)
        founded, owned, updated = %i[founded_on owned_since systems_updated_on].map do |field|
          date(applicant, field).tap { |day| raise Invalid.new(field, "is after effective_on") if day && day > starts }
        end
        built = applicant[:year_built]
        raise Invalid.new(:year_built, "is not a year") unless built.nil? || built.is_a?(Integer)
        raise Invalid.new(:year_built, "is after effective_on") if built && built > starts.year
        raise Invalid.new(:owned_since, "is before founded_on") if founded && owned && owned < founded
        raise Invalid.new(:systems_updated_on, "is before year_built") if built && updated && updated.year < built

        {
          years_in_business: founded && whole_years(founded, starts),
          years_owned: owned && whole_years(owned, starts),
          building_age: built && starts.year - built,
          systems_age: updated && whole_years(updated, starts)
        }
      end

      def date(applicant, field)
        value = applicant[field]
        raise Invalid.new(field, "is not a date") unless value.nil? || value.instance_of?(Date)

        value
      end

      def known_class(code)
        return code if code.nil? || Fields::CLASS_CODES.include?(code)

        Fields::UNKNOWN_CLASS
      end

      def checked(facts)
        Fields::DOMAIN.each do |field, allowed|
          value = facts[field]
          next if value.nil? && Fields::OPTIONAL.key?(field)
          raise Invalid.new(field, "is missing") if value.nil?
          raise Invalid.new(ANSWER_BEHIND.fetch(field, field), "is outside the declared domain") unless inside?(allowed, value)
        end
        new(**facts)
      end

      def inside?(allowed, value)
        allowed.is_a?(Range) ? value.is_a?(Integer) && allowed.cover?(value) : allowed.include?(value)
      end
    end
  end
end
