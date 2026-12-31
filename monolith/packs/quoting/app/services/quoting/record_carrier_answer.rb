# frozen_string_literal: true

module Quoting
  # Turns an answer of a carrier into a quote. The same answer again changes nothing, a correction gives the quote a new
  # version, and a quote that is bound does not change any more. Late is fine.
  module RecordCarrierAnswer
    LIFE = 30.days
    AGENCY = Access::Actor.new(tenant_id: nil, user_id: nil, agent: "carrier", session_id: nil, scopes: [])

    class << self
      # => :stored, :known, or :taken_back when the decision behind the request is gone
      def call(tenant_id, quote_request_id, answer)
        Access::Tenancy.within(tenant_id) do
          request = QuoteRequest.lock.find(quote_request_id)
          # Whoever steps back waits for this row or is waited for. A quote never stands on a decision taken back.
          decision = DecisionRow.current.lock.find_by(application_id: request.application_id, application_version: request.application_version, carrier: request.carrier)
          next :taken_back unless decision && decision.answer.quotable?

          quote = QuoteRow.find_by(quote_request_id: request.id)
          next :known if quote && (quote.status == "bound" || quote.version >= answer.revision)

          quote ? correct(quote, answer) : issue(request, decision, answer)
          :stored
        end
      end

      private

      def correct(quote, answer)
        quote.update!(premium: answer.premium, version: answer.revision)
        note("quote.corrected", quote)
      end

      def issue(request, decision, answer)
        application = Intake::Applications.get(request.application_id)
        bindable = decision.answer.outcome == :accept && answer.premium
        effective_on = Date.iso8601(decision.applicant.fetch("effective_on"))
        quote = QuoteRow.create!(
          quote_request_id: request.id, application_id: request.application_id, application_version: request.application_version,
          carrier: request.carrier, line: application.line, state: application.state, status: bindable ? "bindable" : "referred",
          premium: answer.premium, cover_limit: request.cover_limit, deductible: request.deductible, version: answer.revision,
          outcome: decision.outcome, reason: decision.reason, rulebook: decision.rulebook, effective_on:, expires_at: LIFE.from_now
        )
        decision.update!(quoted_at: Time.current)
        request.update!(status: "quoted")
        note("quote.issued", quote)
      end

      def note(action, quote)
        Access::Audit.append(AGENCY, action, subject: "quote/#{quote.id}", carrier: quote.carrier, version: quote.version, premium: quote.premium,
                                             outcome: quote.outcome, reason: quote.reason, rulebook: quote.rulebook)
      end
    end
  end
end
