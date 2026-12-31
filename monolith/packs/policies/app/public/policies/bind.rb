# frozen_string_literal: true

module Policies
  # The one way to bind. Every door ends here: the web app, v1 and v2. So no door can be the one with the weaker rule.
  module Bind
    class << self
      # Doing it again gives the same policy.
      def call(actor:, quote_id:, confirmation:)
        person!(actor)
        Access::Tenancy.within(actor.tenant_id) do
          # The application first, then the quote. Two binds of one application stand in line here.
          application = Intake::Applications.hold(Quoting::Quotes.get(quote_id).application_id)
          quote = Quoting::Quotes.hold(quote_id)
          bound = PolicyRow.find_by(application_id: application.id)
          next again(bound, quote) if bound

          Confirmation.check!(confirmation, actor, quote)
          bindable!(quote, application)
          Access::Authority.bind!(actor, carrier: quote.carrier, line: quote.line, state: quote.state, premium: quote.premium)
          write(actor, application, quote)
        end
      rescue Access::Refused => e
        Access::Audit.refused(actor, "policy.bind", e.code, subject: "quote/#{quote_id}")
        raise
      end

      private

      # An agent may run a quote. Only a person, signed in with a password and still signed in, may bind.
      def person!(actor)
        refuse!(:forbidden, :agent_cannot_bind, "An agent cannot bind. The person confirms in the web app.") if actor.agent?
        actor.allow!(Access::Actor::BIND)
        refuse!(:unauthenticated, :session_ended, "Sign in again.") unless Access::Sessions.live?(actor)
      end

      def again(bound, quote)
        return Policy.of(bound) if bound.quote_id == quote.id

        refuse!(:conflict, :application_bound, "Another quote of this application is bound.")
      end

      def bindable!(quote, application)
        refuse!(:conflict, :quote_not_bindable, "An underwriter has to decide first.") unless quote.status == "bindable" && quote.outcome == "accept"
        refuse!(:conflict, :quote_outdated, "The application changed after this quote.") unless quote.application_version == application.version
        refuse!(:conflict, :quote_expired, "This quote has expired.") unless quote.expires_at.future?
        refuse!(:conflict, :effective_date_passed, "Cover cannot start in the past.") if quote.effective_on < Time.current.to_date
      end

      def write(actor, application, quote)
        row = PolicyRow.create!(application_id: application.id, quote_id: quote.id, bound_by: actor.user_id, carrier: quote.carrier, premium: quote.premium,
                                cover_limit: quote.cover_limit, deductible: quote.deductible, effective_on: quote.effective_on,
                                binder_number: "B-#{SecureRandom.alphanumeric(10).upcase}", bound_at: Time.current)
        Quoting::Quotes.bound(quote.id)
        Intake::Applications.close(application.id)
        Access::Outbox.add("policy.bound", policy_id: row.id)
        Access::Audit.append(actor, "policy.bound", subject: "policy/#{row.id}", quote: quote.id, version: quote.version, premium: quote.premium,
                             rulebook: quote.rulebook, confirmed_by: actor.user_id)
        Policy.of(row)
      end

      def refuse!(kind, code, message) = raise(Access::Refused.new(kind, code, message))
    end
  end
end
