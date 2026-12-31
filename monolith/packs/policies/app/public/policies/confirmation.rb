# frozen_string_literal: true

module Policies
  # What a person saw before saying yes, signed. Only the web app hands it out, to the browser session of that person,
  # so an agent that got hold of a person's API token still has nothing to bind with.
  module Confirmation
    LIFE = 10.minutes
    SEEN = %i[id premium cover_limit deductible version].freeze

    class << self
      def issue(actor, quote)
        verifier.generate(facts(actor, quote), expires_in: LIFE, purpose: :bind)
      end

      def check!(text, actor, quote)
        seen = verifier.verified(text.to_s, purpose: :bind)
        raise refused(:confirmation_missing, "A person has to confirm this quote in the web app first.") if seen.nil?
        raise refused(:confirmation_of_another, "This confirmation belongs to another session.") unless seen["session"] == actor.session_id
        raise refused(:quote_changed, "The quote is not the one that was confirmed. Look at it again.", :conflict) unless seen == facts(actor, quote)
      end

      private

      def facts(actor, quote)
        SEEN.to_h { |name| [name.to_s, quote.public_send(name)] }.merge("expires_at" => quote.expires_at.iso8601(6), "session" => actor.session_id)
      end

      def refused(code, message, kind = :forbidden) = Access::Refused.new(kind, code, message)
      def verifier = Rails.application.message_verifier("policies/confirmation")
    end
  end
end
