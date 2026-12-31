# frozen_string_literal: true

module Quoting
  # Counts over all tenants, on purpose. See the migration.
  class ShadowTally < Access::Record
    def self.count!(carrier:, rulebook:, evaluator_source:, mismatch:)
      upsert({ carrier: carrier.to_s, rulebook:, evaluator_source:, requests: 1, mismatches: mismatch ? 1 : 0 },
             unique_by: %i[carrier rulebook evaluator_source], record_timestamps: false,
             on_duplicate: Arel.sql("requests = shadow_tallies.requests + 1, mismatches = shadow_tallies.mismatches + excluded.mismatches"))
    end

    def self.read(carrier:, rulebook:, evaluator_source:)
      requests, mismatches = where(carrier: carrier.to_s, rulebook:, evaluator_source:).pick(:requests, :mismatches)
      { requests: requests || 0, mismatches: mismatches || 0 }
    end
  end
end
