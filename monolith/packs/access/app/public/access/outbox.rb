# frozen_string_literal: true

module Access
  # Work that has to happen if, and only if, the transaction commits. The jobs live in another database, so a job
  # cannot be part of the transaction; this row can. It may be handed over twice, never lost: each job bears that.
  module Outbox
    BATCH = 100

    class << self
      attr_writer :routes

      def add(topic, **payload)
        raise ArgumentError, "nobody listens to #{topic}" unless @routes.key?(topic)

        OutboxEvent.create!(topic:, payload:)
      end

      # => how many were handed over
      def relay(tenant_id)
        Tenancy.within(tenant_id) do
          events = OutboxEvent.where(published_at: nil).order(:id).limit(BATCH).lock("for update skip locked").to_a
          events.each { |event| @routes.fetch(event.topic).constantize.perform_later(tenant_id, event.payload) }
          OutboxEvent.where(id: events.map(&:id)).update_all(published_at: Time.current)
          events.size
        end
      end
    end
  end
end
