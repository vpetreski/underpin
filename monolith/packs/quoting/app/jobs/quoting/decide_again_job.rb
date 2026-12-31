# frozen_string_literal: true

module Quoting
  # After a step back: every application without a quote is decided again, by the legacy code. Whoever is faster than
  # this job gets the same from Decisions.ensure.
  class DecideAgainJob < Access::Job
    def perform(tenant_id, payload)
      carrier = payload.fetch("carrier")
      waiting = Access::Tenancy.within(tenant_id) do
        DecisionRow.can_still_start.where(carrier:, superseded_by: "step_back").where(<<~SQL).distinct.pluck(:application_id)
          not exists (select from decisions newer
                      where newer.application_id = decisions.application_id and newer.application_version = decisions.application_version
                        and newer.carrier = decisions.carrier and newer.superseded_at is null)
        SQL
      end
      waiting.each do |application_id|
        Decisions.ensure(tenant_id, application_id, carriers: [carrier])
      rescue Access::Refused => e
        Rails.logger.info("application #{application_id} is not decided again: #{e.code}")
      end
    end
  end
end
