# frozen_string_literal: true

module Quoting
  # Asks one carrier for a price. The carrier gets the same reference on every attempt, so it can recognise us, and
  # whatever it sends twice is stored once.
  class AskCarrierJob < Access::Job
    # The decision was taken back while the carrier was thinking. The next attempt decides first.
    class TakenBack < StandardError; end

    ATTEMPTS = 4

    retry_on SimulatedCarriers::TimedOut, TakenBack, wait: :polynomially_longer, attempts: ATTEMPTS do |job, _error|
      tenant_id, payload = job.arguments
      Access::Tenancy.within(tenant_id) do
        QuoteRequest.where(id: payload.fetch("quote_request_id"), status: "waiting").update_all(status: "timed_out", updated_at: Time.current)
      end
    end

    def perform(tenant_id, payload)
      request = Access::Tenancy.within(tenant_id) { QuoteRequest.find(payload.fetch("quote_request_id")) }
      return unless request.status == "waiting"

      decision = decide(tenant_id, request)
      asked = Access::Tenancy.within(tenant_id) { ask(request, decision) }
      return if asked.nil?

      Engines.carriers.fetch(request.carrier).call(asked).each do |answer|
        raise TakenBack if RecordCarrierAnswer.call(tenant_id, request.id, answer) == :taken_back
      end
    end

    private

    # The decision may have been taken back since the quote was asked for. => nil when nobody can decide any more, because the
    # policy would start in the past by now
    def decide(tenant_id, request)
      Decisions.ensure(tenant_id, request.application_id, carriers: [request.carrier]).fetch(request.carrier)
    rescue Access::Refused
      nil
    end

    def ask(request, decision)
      wanted = decision && decision.application_version == request.application_version && decision.answer.quotable?
      return request.update!(status: "withdrawn") && nil unless wanted

      QuoteRequest.where(id: request.id).update_all("attempts = attempts + 1")
      application = Intake::Applications.get(request.application_id)
      SimulatedCarriers::Asked.new(reference: request.reference, attempt: request.attempts + 1, outcome: decision.answer.outcome,
                                   line: application.line, answers: application.answers, cover_limit: request.cover_limit,
                                   deductible: request.deductible)
    end
  end
end
