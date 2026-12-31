# frozen_string_literal: true

module Quoting
  # Two questions, two counts, over all tenants on purpose; see the migration. How many of the answers were different is
  # never set back, by nobody: the bound would be worth nothing. How many answers came since the last silence starts again
  # with every silence, because then nobody got a wrong answer: the legacy code answered.
  class ShadowTally < Access::Record
    COUNTS = %i[requests mismatches answered_in_a_row].freeze

    # `result`: equal, different or failed
    def self.count!(carrier:, rulebook:, evaluator_source:, result:)
      answered = result == "failed" ? 0 : 1
      upsert({ carrier: carrier.to_s, rulebook:, evaluator_source:, requests: answered, mismatches: result == "different" ? 1 : 0, answered_in_a_row: answered },
             unique_by: %i[carrier rulebook evaluator_source], record_timestamps: false,
             on_duplicate: Arel.sql("requests = shadow_tallies.requests + excluded.requests, mismatches = shadow_tallies.mismatches + excluded.mismatches, " \
                                    "answered_in_a_row = (shadow_tallies.answered_in_a_row + 1) * excluded.answered_in_a_row"))
    end

    def self.read(carrier:, rulebook:, evaluator_source:)
      COUNTS.zip(where(carrier: carrier.to_s, rulebook:, evaluator_source:).pick(*COUNTS) || [0, 0, 0]).to_h
    end
  end
end
