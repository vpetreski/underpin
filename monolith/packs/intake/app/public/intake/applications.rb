# frozen_string_literal: true

module Intake
  # Taking in an application and keeping it. Every change of an answer gives it a new version, and with that every
  # decision and every quote made for the old one stops counting.
  module Applications
    ENUMS = {
      line: Appetite::Fields::LINES, state: Appetite::Fields::STATES, kind: Appetite::Fields::KINDS
    }.freeze
    DATES = %i[effective_on founded_on owned_since systems_updated_on].freeze
    INTEGERS = %i[revenue payroll employees power_units owner_trade_years loss_count_3y loss_total_3y year_built coast_feet online_pct liquor_pct].freeze
    BOOLEANS = %i[building_cover sprinklered has_prior_wc].freeze
    REQUIRED = %i[line state class_code kind effective_on].freeze
    ANSWERS = [*ENUMS.keys, :class_code, *DATES, *INTEGERS, *BOOLEANS].freeze

    class << self
      def create(actor, given)
        actor.allow!("applications:write")
        given = given.symbolize_keys
        name = business_name(given)
        answers = checked(blank.merge(read(given)))
        Access::Tenancy.within(actor.tenant_id) do
          row = Submission.create!(business_name: name, **to_columns(answers))
          Access::Audit.append(actor, "application.created", subject: "application/#{row.id}", version: 1, answers:)
          snapshot(row)
        end
      end

      def change(actor, id, given)
        actor.allow!("applications:write")
        given = given.symbolize_keys
        Access::Tenancy.within(actor.tenant_id) do
          row = Submission.lock.find_by(id:) || missing!
          raise Access::Refused.new(:conflict, :application_closed, "This application is bound and cannot change.") if row.closed_at

          answers = checked(snapshot(row).answers.merge(read(given)))
          row.assign_attributes(to_columns(answers))
          row.business_name = business_name(given) if given.key?(:business_name)
          next snapshot(row) unless row.changed?

          changed = row.changed.map(&:to_sym) & ANSWERS
          row.version += 1 if changed.any?
          row.save!
          Access::Audit.append(actor, "application.changed", subject: "application/#{row.id}", version: row.version, answers: answers.slice(*changed))
          snapshot(row)
        end
      end

      def find(actor, id)
        actor.allow!("applications:read")
        Access::Tenancy.within(actor.tenant_id) { get(id) }
      end

      def list(actor)
        actor.allow!("applications:read")
        Access::Tenancy.within(actor.tenant_id) { Submission.order(id: :desc).limit(100).map { |row| snapshot(row) } }
      end

      # For the other packs, inside a transaction of the tenant.
      def get(id) = snapshot(Submission.find_by(id:) || missing!)
      def hold(id) = snapshot(Submission.lock.find_by(id:) || missing!)
      def hold_shared(id) = snapshot(Submission.lock("for share").find_by(id:) || missing!)
      # A query for a condition of theirs: the version of the application in that column, if it is not bound. It names one
      # application, so that PostgreSQL looks each up by its number and never chooses to read them all.
      def open_version_of(column) = Submission.where(closed_at: nil).where(Submission.arel_table[:id].eq(column)).select(:version)
      def close(id) = Submission.where(id:).update_all(closed_at: Time.current)

      private

      def missing! = raise(Access::Refused.new(:not_found, :application_unknown, "There is no such application."))
      def blank = ANSWERS.to_h { |field| [field, nil] }

      def snapshot(row)
        answers = ANSWERS.to_h { |field| [field, ENUMS.key?(field) ? row[field].to_sym : row[field]] }
        Application.new(id: row.id, business_name: row.business_name, version: row.version, closed: !row.closed_at.nil?, answers:)
      end

      def to_columns(answers) = answers.transform_values { |value| value.is_a?(Symbol) ? value.to_s : value }

      def business_name(given)
        name = given[:business_name]
        return name.strip if name.is_a?(String) && name.strip.length.between?(1, 200)

        invalid!(:business_name, "has to be a name")
      end

      def read(given)
        (given.keys - ANSWERS - [:business_name]).first&.then { |field| invalid!(field, "is not a field of an application") }
        given.slice(*ANSWERS).to_h { |field, value| [field, value.nil? ? nil : cast(field, value)] }
      end

      def cast(field, value)
        if ENUMS.key?(field)
          ENUMS[field].find { |allowed| allowed.to_s == value.to_s } || invalid!(field, "is not one of #{ENUMS[field].join(", ")}")
        elsif DATES.include?(field)
          value.instance_of?(Date) ? value : Date.iso8601(value.is_a?(String) && value.length == 10 ? value : "")
        elsif INTEGERS.include?(field)
          value.is_a?(Integer) ? value : invalid!(field, "is not a whole number")
        elsif BOOLEANS.include?(field)
          [true, false].include?(value) ? value : invalid!(field, "is not true or false")
        else
          value.is_a?(String) && value.match?(/\A(20(17|22)-\d{6}|unknown)\z/) ? value : invalid!(field, "is not an edition and a NAICS code, such as 2022-722511")
        end
      rescue Date::Error
        invalid!(field, "is not a date")
      end

      # The rules' own derivation decides what a possible applicant is. It says no here, not later in front of a carrier.
      def checked(answers)
        REQUIRED.each { |field| invalid!(field, "is missing") if answers[field].nil? }
        Appetite::Facts.derive(answers.merge(carrier: Appetite::Fields::CARRIERS.first, quoted_on: Time.current.to_date))
        answers
      rescue Appetite::Facts::Invalid => e
        invalid!(e.field == :quoted_on ? :effective_on : e.field, e.field == :quoted_on ? "is in the past" : e.message.delete_prefix("#{e.field} "))
      end

      def invalid!(field, problem) = raise(Access::Refused.new(:invalid, :answer_invalid, "#{field} #{problem}", field:))
    end
  end
end
