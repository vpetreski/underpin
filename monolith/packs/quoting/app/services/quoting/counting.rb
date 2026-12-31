# frozen_string_literal: true

module Quoting
  # A request writes its own comparison and touches no count, so no request waits for another one here. The counting comes
  # afterwards: one worker at a time, in the order of the comparisons, in batches. Each comparison says itself whether it was
  # counted. A mark such as "counted up to 500" would pass over number 499 when its transaction ends later.
  module Counting
    BATCH = 1_000
    LINE = "hashtextextended('shadow_tallies', 0)"

    class << self
      # A step of the switch waits for its turn, because it decides on the counts. A job does not (`wait: false`): whoever counts
      # at the moment counts for it too, and its worker is free for prices.
      def call(wait: true) = Access::Tenancy.each_tenant_id { |tenant_id| of(tenant_id, wait:) }

      # One agency, also inside a transaction of that agency.
      def of(tenant_id, wait: true) = (nil while count(tenant_id, wait) == BATCH)

      private

      def my_turn?(wait)
        lock = wait ? "pg_advisory_xact_lock(#{LINE}) is not null" : "pg_try_advisory_xact_lock(#{LINE})"
        Access::Record.lease_connection.select_value("select #{lock}")
      end

      def count(tenant_id, wait)
        Access::Tenancy.within(tenant_id) do
          next 0 unless my_turn?(wait)

          rows = Comparison.where(counted_at: nil).order(:id).limit(BATCH).pluck(:carrier, :rulebook, :evaluator_source, :id, :result)
          rows.group_by { |row| row.first(3) }.each { |key, some| ShadowTally.add(%i[carrier rulebook evaluator_source].zip(key).to_h, some.map { |row| row.last(2) }) }
          Comparison.where(id: rows.map { |row| row[3] }).update_all(counted_at: Time.current) if rows.any?
          rows.size
        end
      end
    end
  end
end
