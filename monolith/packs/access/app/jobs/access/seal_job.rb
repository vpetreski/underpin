# frozen_string_literal: true

module Access
  class SealJob < Job
    def perform = Tenancy.each_tenant_id { |tenant_id| nil while Audit.seal(tenant_id) == Audit::BATCH }
  end
end
