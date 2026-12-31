# frozen_string_literal: true

module Access
  # What happened. A request only adds its entry and waits for nobody. About a second later a job gives the new entries their
  # place in a chain: every seal carries the hash of the one before it. The text that is hashed is the text that is stored.
  #
  # The chain is not made by the request, because then all writers of an agency stand in one line until the disk has the
  # commit of the one in front. One slow moment of the disk, and requests are turned away.
  #
  # Limits: until it is sealed an entry is as safe as any other row. And whoever may write to the tables as their owner can cut
  # the end off or build a new chain. That shows only against a head that was noted somewhere else; `verify` takes such a head.
  module Audit
    START = "0" * 64
    BATCH = 500
    # `unsealed`: entries without a seal. `oldest_unsealed`: the age of the oldest in seconds; more than a few mean that the job stands still.
    Report = Data.define(:intact, :broken_at, :seq, :digest, :unsealed, :oldest_unsealed)

    class << self
      def append(actor, action, subject:, **data)
        payload = JSON.generate({ at: Time.current.utc.iso8601(6), action:, sub: actor.user_id, act: actor.agent, session: actor.session_id, subject:, data: })
        entry = AuditEntry.create!(payload:)
        UnsealedEntry.create!(entry_id: entry.id)
      end

      # A refusal undoes its transaction, so it is written down after that one has ended.
      def refused(actor, action, code, subject:)
        write = -> { Tenancy.within(actor.tenant_id) { append(actor, "#{action}.refused", subject:, code:) } }
        return write.call unless Tenancy.current

        transaction = Record.current_transaction
        transaction.after_rollback(&write)
        transaction.after_commit(&write)
      end

      # Gives the entries that have no seal their place in the chain. An entry whose transaction took long has a low id and comes
      # late; it is on the list of work all the same. => how many were on the list
      def seal(tenant_id)
        Tenancy.within(tenant_id) do
          next 0 unless only_sealer?(tenant_id)

          listed = UnsealedEntry.order(:entry_id).limit(BATCH).pluck(:entry_id)
          next 0 if listed.empty?

          seq, head = AuditSeal.order(seq: :desc).pick(:seq, :digest) || [0, START]
          seals = AuditEntry.where(id: listed).where.missing(:seal).order(:id).pluck(:id, :payload).map do |entry_id, payload|
            previous = head
            head = digest(previous, payload)
            { tenant_id:, seq: seq += 1, entry_id:, previous:, digest: head }
          end
          AuditSeal.insert_all!(seals) if seals.any?
          UnsealedEntry.where(entry_id: listed).delete_all
          listed.size
        end
      end

      def verify(expected: nil)
        seq = 0
        head = START
        met = expected.nil?
        broken_at = nil
        each_link do |place, previous, digest, payload|
          linked = place == seq + 1 && previous == head && digest == digest(head, payload)
          break broken_at = seq + 1 unless linked

          seq = place
          head = digest
          met ||= expected == { seq:, digest: head }
        end
        broken_at ||= expected[:seq] unless met
        Report.new(broken_at.nil?, broken_at, seq, head, *unsealed)
      end

      def entries(action: nil)
        entries = action ? AuditEntry.where(action:) : AuditEntry
        entries.order(:id).pluck(:payload).map { |text| JSON.parse(text) }
      end

      private

      # Two at once would give the same places. The second leaves the work to the first. No request asks for this lock.
      def only_sealer?(tenant_id)
        Record.lease_connection.select_value("select pg_try_advisory_xact_lock(hashtextextended('seal:' || $1, 0))", "Seal", [tenant_id.to_s])
      end

      # In batches, because a chain grows for years. The first has no lower end, so a seal with the number 0 is found too.
      def each_link(&)
        links = AuditSeal.left_joins(:entry).order(:seq).limit(BATCH)
        rows = links.pluck(:seq, :previous, :digest, :payload)
        until rows.empty?
          rows.each(&)
          rows = links.where("seq > ?", rows.last.first).pluck(:seq, :previous, :digest, :payload)
        end
      end

      # Asks the entries themselves and not the list of work. => how many, and the age of the oldest
      def unsealed
        count, oldest = AuditEntry.where.missing(:seal).pick(Arel.sql("count(*)"), Arel.sql("min(payload::jsonb ->> 'at')"))
        [count, oldest && Time.current - Time.iso8601(oldest)]
      end

      def digest(previous, payload) = Digest::SHA256.hexdigest("#{previous}\n#{payload}")
    end
  end
end
