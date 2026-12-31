# frozen_string_literal: true

module Access
  class RelayJob < Job
    def perform = Tenancy.each_tenant_id { |tenant_id| Outbox.relay(tenant_id) }
  end
end
