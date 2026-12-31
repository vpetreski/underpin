# frozen_string_literal: true

module Policies
  # The carrier writes the policy after the binder. The number follows from the policy, so a second run changes nothing.
  class IssueJob < Access::Job
    CARRIER = Access::Actor.new(tenant_id: nil, user_id: nil, agent: "carrier", session_id: nil, scopes: [])

    def perform(tenant_id, payload)
      Access::Tenancy.within(tenant_id) do
        row = PolicyRow.lock.find(payload.fetch("policy_id"))
        next if row.status == "issued"

        row.update!(status: "issued", policy_number: format("%s-%08d", row.carrier.first(3).upcase, row.id), issued_at: Time.current)
        Access::Audit.append(CARRIER, "policy.issued", subject: "policy/#{row.id}", policy_number: row.policy_number)
      end
    end
  end
end
