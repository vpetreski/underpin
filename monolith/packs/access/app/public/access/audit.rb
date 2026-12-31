# frozen_string_literal: true

module Access
  # What happened, in a chain: every entry carries the hash of the one before it. The text that was hashed is the text
  # that is stored. Write to it last in a transaction, because the entries of a tenant wait for each other.
  #
  # Limit: whoever may write to the table as its owner can cut the end off or build a new chain. That shows only against
  # a head that was noted somewhere else; `verify` takes such a head.
  module Audit
    START = "0" * 64
    Report = Data.define(:intact, :broken_at, :seq, :digest)

    class << self
      def append(actor, action, subject:, **data)
        tenant = Tenancy.current!
        Record.lease_connection.exec_query("select pg_advisory_xact_lock(hashtextextended('audit:' || $1, 0))::text", "Audit", [tenant.to_s])
        seq, previous = AuditEntry.order(seq: :desc).pick(:seq, :digest) || [0, START]
        payload = JSON.generate({ seq: seq + 1, at: Time.current.iso8601(6), action:, sub: actor.user_id, act: actor.agent,
                                  session: actor.session_id, subject:, data: })
        AuditEntry.create!(seq: seq + 1, payload:, previous:, digest: digest(previous, payload))
      end

      # A refusal undoes its transaction, so it is written down after that one has ended.
      def refused(actor, action, code, subject:)
        write = -> { Tenancy.within(actor.tenant_id) { append(actor, "#{action}.refused", subject:, code:) } }
        return write.call unless Tenancy.current

        transaction = Record.current_transaction
        transaction.after_rollback(&write)
        transaction.after_commit(&write)
      end

      def verify(expected: nil)
        seq = 0
        head = START
        met = expected.nil?
        AuditEntry.order(:seq).each do |entry|
          linked = entry.seq == seq + 1 && entry.previous == head && entry.digest == digest(head, entry.payload) &&
                   JSON.parse(entry.payload)["seq"] == entry.seq
          return Report.new(false, seq + 1, seq, head) unless linked

          seq = entry.seq
          head = entry.digest
          met ||= expected == { seq:, digest: head }
        end
        Report.new(met, met ? nil : expected[:seq], seq, head)
      end

      def entries(action: nil)
        entries = action ? AuditEntry.where("payload::jsonb ->> 'action' = ?", action) : AuditEntry
        entries.order(:seq).pluck(:payload).map { |text| JSON.parse(text) }
      end

      private

      def digest(previous, payload) = Digest::SHA256.hexdigest("#{previous}\n#{payload}")
    end
  end
end
