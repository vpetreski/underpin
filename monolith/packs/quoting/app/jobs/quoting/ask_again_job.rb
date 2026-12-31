# frozen_string_literal: true

module Quoting
  # A job can be lost: its worker was killed, or the database was away for longer than the retries last. Its request says
  # `waiting` and nobody would ask again. After this time no retry is still on its way, so it goes through the outbox once more.
  class AskAgainJob < Access::Job
    AFTER = 15.minutes

    def perform
      Access::Tenancy.each_tenant_id do |tenant_id|
        Access::Tenancy.within(tenant_id) do
          lost = QuoteRequest.where(status: "waiting", updated_at: ..AFTER.ago).lock("for update skip locked").pluck(:id)
          QuoteRequest.where(id: lost).update_all(updated_at: Time.current)
          lost.each { |id| Access::Outbox.add("quote.requested", quote_request_id: id) }
        end
      end
    end
  end
end
