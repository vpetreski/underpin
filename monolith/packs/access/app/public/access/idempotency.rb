# frozen_string_literal: true

module Access
  # The same key gets the same answer, and the work is done once. Key, work and answer are one transaction: a second
  # request with the key waits for the first one at the unique index, and a crash leaves nothing behind.
  module Idempotency
    Response = Data.define(:status, :body, :replayed)

    class << self
      def run(actor, key:, fingerprint:)
        Tenancy.within(actor.tenant_id) do
          first = IdempotencyKey.insert({ user_id: actor.user_id, tenant_id: actor.tenant_id, key:, fingerprint:, created_at: Time.current },
                                        unique_by: %i[tenant_id user_id key]).any?
          row = IdempotencyKey.find_by!(user_id: actor.user_id, key:)
          unless row.fingerprint == fingerprint
            raise Refused.new(:invalid, :idempotency_key_reused, "This key was used for another request.")
          end
          next Response.new(row.status, row.body, true) unless first

          status, body = yield
          row.update!(status:, body: JSON.generate(body))
          Response.new(status, row.body, false)
        end
      end
    end
  end
end
