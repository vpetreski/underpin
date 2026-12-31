# frozen_string_literal: true

module Access
  # Once a day. These rows have done their work; the audit keeps what happened.
  class ClearJob < Job
    KEEP = 30.days

    def perform
      Tenancy.each_tenant_id do |tenant_id|
        Tenancy.within(tenant_id) do
          OutboxEvent.where(published_at: ...KEEP.ago).delete_all
          IdempotencyKey.where(created_at: ...KEEP.ago).delete_all
          Session.where(expires_at: ...KEEP.ago).delete_all
        end
      end
    end
  end
end
