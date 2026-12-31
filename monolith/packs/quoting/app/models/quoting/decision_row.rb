# frozen_string_literal: true

module Quoting
  class DecisionRow < Access::Record
    self.table_name = "decisions"

    scope :current, -> { where(superseded_at: nil) }
    scope :can_still_start, -> { where(effective_on: Time.current.to_date..) }
    # No quote yet, for the answers as they are now, of an application that is not bound and can still start.
    scope :still_open, -> { current.can_still_start.where(quoted_at: nil).where("decisions.application_version = (#{Intake::Applications.open_version_of(arel_table[:application_id]).to_sql})") }

    def answer = Answer.new(outcome: outcome.to_sym, field: field&.to_sym, reason: reason.to_sym)
  end
end
