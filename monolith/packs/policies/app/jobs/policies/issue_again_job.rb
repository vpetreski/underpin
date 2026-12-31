# frozen_string_literal: true

module Policies
  # The same as Quoting::AskAgainJob, for a policy that was bound and whose number never came.
  class IssueAgainJob < Access::Job
    AFTER = 15.minutes

    def perform
      Access::Tenancy.each_tenant_id do |tenant_id|
        Access::Tenancy.within(tenant_id) do
          lost = PolicyRow.where(status: "bound", updated_at: ..AFTER.ago).lock("for update skip locked").pluck(:id)
          PolicyRow.where(id: lost).update_all(updated_at: Time.current)
          lost.each { |id| Access::Outbox.add("policy.bound", policy_id: id) }
        end
      end
    end
  end
end
