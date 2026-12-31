# frozen_string_literal: true

module Quoting
  # The service asked beside the legacy code. A different answer and no answer in time are two results, counted apart.
  Compared = Data.define(:legacy, :service, :failure, :took_ms) do
    def self.ask(legacy, rulebook, evaluator_source, facts)
      asked_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      service, failure = begin
        [Engines.service.decide(rulebook:, facts:, evaluator_source:).first, nil]
      rescue AppetiteClient::Failed => e
        [nil, e.message]
      end
      new(legacy:, service:, failure:, took_ms: ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - asked_at) * 1_000).round)
    end

    def failed? = service.nil?

    def result
      return "failed" if failed?

      legacy.same_as?(service) ? "equal" : "different"
    end

    # One row of its own. Counting it is the work of Counting.
    def record(decision_id, carrier, rulebook, evaluator_source)
      Comparison.create!(decision_id:, carrier:, rulebook:, evaluator_source:, result:, failure:, took_ms:, legacy: legacy.to_h, service: service&.to_h,
                         reason_differs: !failed? && legacy.reason != service.reason)
      tell(decision_id, carrier, rulebook)
    end

    # The line in the log, once the transaction has ended well.
    def tell(decision_id, carrier, rulebook)
      tenant = Access::Tenancy.current!
      ActiveRecord.after_all_transactions_commit { Events.write("appetite.compared", tenant:, decision: decision_id, carrier:, rulebook:, result:) }
    end
  end
end
