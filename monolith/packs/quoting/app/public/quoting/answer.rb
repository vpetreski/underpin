# frozen_string_literal: true

module Quoting
  Answer = Data.define(:outcome, :field, :reason) do
    def self.from(hash) = new(outcome: hash.fetch(:outcome), field: hash[:field], reason: hash.fetch(:reason))

    # Another reason is worth a note. Another outcome, or another question, is another answer.
    def same_as?(other) = outcome == other.outcome && field == other.field
    def quotable? = %i[accept refer].include?(outcome)
  end
end
