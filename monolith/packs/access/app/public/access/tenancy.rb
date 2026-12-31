# frozen_string_literal: true

module Access
  # The only way to a tenant's rows. The tenant is set for one transaction and is gone with it, so a connection that
  # goes back to the pool remembers nobody. Without it PostgreSQL answers with no rows.
  module Tenancy
    class Missing < StandardError; end
    class Crossed < StandardError; end
    class StillOpen < StandardError; end

    KEY = :underpin_tenant

    class << self
      def within(tenant_id)
        raise Missing, "no tenant" if tenant_id.nil?

        if current
          raise Crossed, "a transaction belongs to one tenant" if current != tenant_id

          return yield
        end

        Record.transaction do
          set(tenant_id)
          yield
        ensure
          ActiveSupport::IsolatedExecutionState[KEY] = nil
          # Rails remembers the answer to a query by its text, and the text does not name the tenant.
          Record.connection_pool.clear_query_cache
        end
      end

      def current = ActiveSupport::IsolatedExecutionState[KEY]
      def current! = current || raise(Missing, "no tenant")

      # Nobody waits for a network while a transaction is open.
      def outside!
        raise StillOpen, "a transaction is open" if current
      end

      # For the jobs. What goes wrong for one agency does not stop the others, and the job still fails in the end.
      def each_tenant_id
        first = nil
        Tenant.order(:id).pluck(:id).each do |tenant_id|
          yield tenant_id
        rescue StandardError => e
          Rails.logger.error("tenant #{tenant_id}: #{e.class} at #{e.backtrace&.first}")
          first ||= e
        end
        raise first if first
      end

      private

      def set(tenant_id)
        Record.connection_pool.clear_query_cache
        Record.lease_connection.exec_query("select set_config('app.tenant', $1, true)", "Tenant", [Integer(tenant_id).to_s])
        ActiveSupport::IsolatedExecutionState[KEY] = tenant_id
      end
    end
  end
end
