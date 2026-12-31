# frozen_string_literal: true

module Quoting
  # A request writes its own comparison and touches no count, so no request waits for another one here. The counting comes
  # afterwards: one worker at a time, in the order of the comparisons, in batches. Each comparison says itself whether it was
  # counted. A mark such as "counted up to 500" would pass over number 499 when its transaction ends later.
  module Counting
    BATCH = 1_000
    ONE_AT_A_TIME = "select pg_advisory_xact_lock(hashtextextended('shadow_tallies', 0))::text"

    class << self
      def call = Access::Tenancy.each_tenant_id { |tenant_id| nil while count(tenant_id) == BATCH }

      private

      def count(tenant_id)
        Access::Tenancy.within(tenant_id) do
          Access::Record.lease_connection.exec_query(ONE_AT_A_TIME)
          rows = Comparison.where(counted_at: nil).order(:id).limit(BATCH).pluck(:carrier, :rulebook, :evaluator_source, :id, :result)
          rows.group_by { |row| row.first(3) }.each { |key, some| ShadowTally.add(%i[carrier rulebook evaluator_source].zip(key).to_h, some.map { |row| row.last(2) }) }
          Comparison.where(id: rows.map { |row| row[3] }).update_all(counted_at: Time.current) if rows.any?
          rows.size
        end
      end
    end
  end
end
