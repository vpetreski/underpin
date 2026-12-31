# frozen_string_literal: true

module Quoting
  # The shadow. The user's request leaves a mark on the decision it stores anyway, and nothing else; this job finds the
  # marks later and asks the service then. So a slow or dead service can neither slow nor fail a request. It has workers of its
  # own: when the service hangs they all wait for it, and prices, policies and the outbox go on.
  class CompareJob < Access::Job
    queue_as :comparison

    BATCH = 50
    CLAIM = 60.seconds

    def perform = Access::Tenancy.each_tenant_id { |tenant_id| nil while sweep(tenant_id) == BATCH }

    private

    def sweep(tenant_id)
      rows = Access::Tenancy.within(tenant_id) { claim }
      rows.each { |row, evaluator_source| compare(tenant_id, row, evaluator_source) }
      rows.size
    end

    # A claim that nobody finished, because the process died, is free again after a minute.
    def claim
      rows = DecisionRow.where(comparison: "waiting").where("claimed_at is null or claimed_at < ?", CLAIM.ago)
                        .order(:id).limit(BATCH).lock("for update skip locked").to_a
      DecisionRow.where(id: rows.map(&:id)).update_all(claimed_at: Time.current)
      sources = SwitchRow.pluck(:carrier, :evaluator_source).to_h
      rows.map { |row| [row, sources[row.carrier]] }
    end

    def compare(tenant_id, row, evaluator_source)
      compared = Compared.ask(row.answer, row.rulebook, evaluator_source, Appetite::Facts.derive(applicant(row)))
      Access::Tenancy.within(tenant_id) do
        # Counted once, also when two workers asked.
        counted = DecisionRow.where(id: row.id, comparison: "waiting").update_all(comparison: "done")
        compared.record(row.id, row.carrier, row.rulebook, evaluator_source) if counted == 1
      end
    end

    # The applicant as it was decided, not as it is now.
    def applicant(row)
      row.applicant.symbolize_keys.to_h do |field, value|
        case field
        when :carrier, :line, :state, :kind then [field, value.to_sym]
        when /_on\z/, :owned_since then [field, value && Date.iso8601(value)]
        else [field, value]
        end
      end
    end
  end
end
