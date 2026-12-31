# frozen_string_literal: true

module Quoting
  class DecisionRow < Access::Record
    self.table_name = "decisions"

    scope :current, -> { where(superseded_at: nil) }

    def answer = Answer.new(outcome: outcome.to_sym, field: field&.to_sym, reason: reason.to_sym)
  end
end
