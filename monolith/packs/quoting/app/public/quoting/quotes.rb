# frozen_string_literal: true

module Quoting
  # Asking for quotes and reading them.
  module Quotes
    COVER_LIMIT = 1_000_000
    COVER_LIMITS = [500_000, 1_000_000, 2_000_000].freeze
    DEDUCTIBLE = 1_000
    DEDUCTIBLES = [500, 1_000, 2_500, 5_000].freeze

    # One line per carrier: what it thinks of the applicant, and whether it was asked for a price.
    Line = Data.define(:carrier, :outcome, :field, :reason, :rulebook, :request)

    Opinion = Data.define(:carrier, :outcome, :field, :reason, :rulebook)

    class << self
      # What the carriers think of the applicant. Nobody is asked for a price.
      def appetite(actor, application_id)
        actor.allow!("quotes:read")
        Decisions.ensure(actor.tenant_id, application_id).values.sort_by(&:carrier).map do |decision|
          Opinion.new(carrier: decision.carrier, outcome: decision.answer.outcome, field: decision.answer.field, reason: decision.answer.reason, rulebook: decision.rulebook)
        end
      end

      # The part that may wait for the appetite service. It opens its own transactions, so call it before `request`.
      def prepare(actor, application_id)
        actor.allow!("quotes:run")
        Decisions.ensure(actor.tenant_id, application_id)
      end

      # An agent may run this for a licensed person. Asking twice asks the carriers once.
      def request(actor, application_id, decisions, cover_limit: COVER_LIMIT, deductible: DEDUCTIBLE)
        actor.allow!("quotes:run")
        invalid!(:cover_limit, COVER_LIMITS) unless COVER_LIMITS.include?(cover_limit)
        invalid!(:deductible, DEDUCTIBLES) unless DEDUCTIBLES.include?(deductible)
        Access::Tenancy.within(actor.tenant_id) do
          application = Intake::Applications.hold_shared(application_id)
          raise Access::Refused.new(:conflict, :application_closed, "This application is bound.") if application.closed
          raise Access::Refused.new(:conflict, :busy, "The application changed meanwhile. Try again.") if stale?(application, decisions)

          Access::Authority.licensed!(actor, state: application.state, line: application.line)
          # A step back since `prepare` may have taken an answer back. What we say here is what stands when we have ended.
          decisions = Decisions.hold(application_id, carriers: decisions.keys)
          lines = decisions.values.sort_by(&:carrier).map { |decision| line(decision, ask(application, decision, cover_limit, deductible)) }
          Access::Audit.append(actor, "quotes.requested", subject: "application/#{application.id}", version: application.version,
                               lines: lines.map(&:to_h))
          lines
        end
      end

      def for_application(actor, application_id)
        actor.allow!("quotes:read")
        Access::Tenancy.within(actor.tenant_id) do
          application = Intake::Applications.get(application_id)
          QuoteRow.where(application_id: application.id, application_version: application.version).order(:carrier, :id).map { |row| snapshot(row, application.version) }
        end
      end

      def find(actor, id)
        actor.allow!("quotes:read")
        Access::Tenancy.within(actor.tenant_id) { get(id) }
      end

      # For the policies pack, inside a transaction of the tenant.
      def get(id) = snapshot(QuoteRow.find_by(id:) || missing!)
      def hold(id) = snapshot(QuoteRow.lock.find_by(id:) || missing!)
      def bound(id) = QuoteRow.where(id:, status: "bindable").update_all(status: "bound", updated_at: Time.current)

      private

      def stale?(application, decisions) = decisions.values.any? { |decision| decision.application_version != application.version }

      # => what became of the request for this carrier
      def ask(application, decision, cover_limit, deductible)
        return "not_asked" unless decision.answer.quotable?
        return "not_appointed" unless Access::Authority.appointed?(decision.carrier)

        wanted = { application_id: application.id, application_version: application.version, carrier: decision.carrier, cover_limit:, deductible: }
        QuoteRequest.insert({ tenant_id: Access::Tenancy.current!, reference: SecureRandom.hex(8), status: "new", **wanted }, unique_by: :index_quote_requests_once)
        request = QuoteRequest.lock.find_by!(wanted)
        if %w[new timed_out].include?(request.status)
          request.update!(status: "waiting")
          Access::Outbox.add("quote.requested", quote_request_id: request.id)
        end
        request.status
      end

      def line(decision, request)
        Line.new(carrier: decision.carrier, outcome: decision.answer.outcome, field: decision.answer.field, reason: decision.answer.reason,
                 rulebook: decision.rulebook, request:)
      end

      # A quote was given for one version of the application. After a new date, or any other new answer, it is withdrawn.
      def snapshot(row, version = Intake::Applications.get(row.application_id).version)
        old = row.status != "bound" && row.application_version != version
        Quote.new(**Quote.members.to_h { |name| [name, row[name]] }, status: old ? "withdrawn" : row.status)
      end

      def missing! = raise(Access::Refused.new(:not_found, :quote_unknown, "There is no such quote."))

      def invalid!(field, allowed)
        raise Access::Refused.new(:invalid, :"#{field}_invalid", "#{field} has to be one of #{allowed.join(", ")}.", field:)
      end
    end
  end
end
