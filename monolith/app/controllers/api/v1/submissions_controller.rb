# frozen_string_literal: true

module Api
  module V1
    class SubmissionsController < BaseController
      # Its own names for the fields, and what they are called today.
      FIELDS = {
        "BusinessName" => :business_name, "LOB" => :line, "State" => :state, "NAICS" => :class_code, "EffDate" => :effective_on, "Renewal" => :kind,
        "AnnualRevenue" => :revenue, "Payroll" => :payroll, "NumEmployees" => :employees, "PowerUnits" => :power_units, "DateEstablished" => :founded_on,
        "OwnedSince" => :owned_since, "YearsExperience" => :owner_trade_years, "NumLosses" => :loss_count_3y, "LossAmount" => :loss_total_3y,
        "BldgCoverage" => :building_cover, "Sprinklers" => :sprinklered, "PriorWC" => :has_prior_wc, "YearBuilt" => :year_built,
        "SystemsUpdated" => :systems_updated_on, "FeetToCoast" => :coast_feet, "PctOnline" => :online_pct, "PctLiquor" => :liquor_pct
      }.freeze
      RESULTS = { accept: "YES", refer: "MAYBE", decline: "NO", not_offered: "N/A", needs_answer: "NEED INFO" }.freeze

      def create
        application = Intake::Applications.create(actor, modern(params.fetch(:submission, {}).permit(*FIELDS.keys).to_h))
        success(SubmissionID: application.id, Status: "RECEIVED")
      end

      def show
        application = Intake::Applications.find(actor, params[:id])
        success(SubmissionID: application.id, Submission: FIELDS.to_h { |old, name| [old, old_form(name, value_of(application, name))] },
                Status: application.closed ? "BOUND" : "RECEIVED")
      end

      def get_quotes
        lines = Quoting::Quotes.request(actor, params[:id], Quoting::Quotes.prepare(actor, params[:id]))
        success(Results: lines.map { |line| { Carrier: line.carrier.upcase, Result: RESULTS.fetch(line.outcome), Msg: (line.field || line.reason).to_s.upcase } })
      end

      def quotes
        quotes = Quoting::Quotes.for_application(actor, params[:id])
        success(Quotes: quotes.map do |quote|
          { QuoteID: quote.id, Carrier: quote.carrier.upcase, Premium: money(quote.premium) || "TBD", Limit: money(quote.cover_limit), Deductible: money(quote.deductible),
            Bindable: quote.status == "bindable" ? "Y" : "N", Expires: day(quote.expires_at) }
        end)
      end

      private

      def value_of(application, name) = name == :business_name ? application.business_name : application.answers.fetch(name)

      # "" and a missing field both meant "not answered".
      def modern(old)
        FIELDS.filter_map { |name, field| [field, new_form(field, old[name].to_s.strip)] if old[name].present? }.to_h.reverse_merge(kind: "new_business")
      end

      def new_form(field, text)
        case field
        when :business_name, :state then text
        when :line then text.downcase
        when :kind then text == "Y" ? "renewal" : "new_business"
        when :class_code then text.include?("-") || text == "unknown" ? text : "2017-#{text}"
        when *Intake::Applications::DATES then Date.strptime(text, "%m/%d/%Y")
        when *Intake::Applications::BOOLEANS then { "Y" => true, "N" => false }.fetch(text) { bad!(field) }
        else Integer(text.delete("$,").sub(/\.0+\z/, ""), 10)
        end
      rescue ArgumentError
        bad!(field)
      end

      def bad!(field) = raise(Access::Refused.new(:invalid, :answer_invalid, "Invalid value for #{FIELDS.key(field)}"))

      def old_form(field, value)
        case field
        when :line then value.to_s.upcase
        when :kind then value == :renewal ? "Y" : "N"
        when :revenue, :payroll, :loss_total_3y then money(value).to_s
        when *Intake::Applications::BOOLEANS then value.nil? ? "" : (value ? "Y" : "N")
        when *Intake::Applications::DATES then day(value).to_s
        else value.to_s
        end
      end
    end
  end
end
