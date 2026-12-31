# frozen_string_literal: true

module Quoting
  # The service asked beside the legacy code. No answer in time counts as a mismatch.
  Compared = Data.define(:legacy, :service, :failure) do
    def self.ask(legacy, rulebook, evaluator_source, facts)
      service, = Engines.service.decide(rulebook:, facts:, evaluator_source:)
      new(legacy:, service:, failure: nil)
    rescue AppetiteClient::Failed => e
      new(legacy:, service: nil, failure: e.message)
    end

    def failed? = service.nil?
    def equal_answers? = !failed? && legacy.same_as?(service)

    def record(decision_id, carrier, rulebook, evaluator_source)
      result = failed? ? "failed" : (equal_answers? ? "equal" : "different")
      Comparison.create!(decision_id:, rulebook:, result:, failure:, legacy: legacy.to_h, service: service&.to_h,
                         reason_differs: !failed? && legacy.reason != service.reason)
      ShadowTally.count!(carrier:, rulebook:, evaluator_source:, mismatch: !equal_answers?)
    end
  end
end
