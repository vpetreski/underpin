# frozen_string_literal: true

module Quoting
  # Two questions, two counts, over all tenants on purpose; see the migration. How many of the answers were different is
  # never set back, by nobody: the bound would be worth nothing. How many answers came since the last silence starts again
  # with every silence, because then nobody got a wrong answer: the legacy code answered. Only Counting writes here.
  class ShadowTally < Access::Record
    COUNTS = %i[requests mismatches answered_in_a_row].freeze

    # `results`: the id of each comparison and whether it was equal, different or failed. An answer from before the last
    # silence is not in the row after it, also when it is counted later.
    def self.add(key, results)
      insert(key, unique_by: %i[carrier rulebook evaluator_source], record_timestamps: false)
      tally = lock.find_by!(key)
      silent, answered = results.partition { |_, result| result == "failed" }
      last = silent.map(&:first).max || 0
      tally.assign_attributes(last_silence: last, answered_in_a_row: 0) if last > tally.last_silence
      tally.requests += answered.size
      tally.mismatches += answered.count { |_, result| result == "different" }
      tally.answered_in_a_row += answered.count { |id, _| id > tally.last_silence }
      tally.save!
    end

    def self.read(carrier:, rulebook:, evaluator_source:)
      COUNTS.zip(where(carrier: carrier.to_s, rulebook:, evaluator_source:).pick(*COUNTS) || [0, 0, 0]).to_h
    end
  end
end
