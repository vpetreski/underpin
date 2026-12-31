# frozen_string_literal: true

require "test_helper"
require "rake"

class AuditTest < ActiveSupport::TestCase
  ONE = "payload like '%\"number\":1}%'"
  ENTRY = "(select id from audit_entries where #{ONE})"

  # A transaction in a thread of its own that has done its work and stays open until `commit`.
  class Held
    def initialize(agency, &work)
      @written = Queue.new
      @gate = Queue.new
      @thread = Thread.new do
        Access::Tenancy.within(agency.id) { work.call && @written.push(true) && @gate.pop }
      ensure
        ActiveRecord::Base.connection_handler.clear_active_connections!
      end
    end

    def written? = @written.pop(timeout: 5)

    def commit
      @gate.close
      @thread.join
    end
  end

  setup do
    @agency = make_agency
    3.times { |number| append("thing.done", number:) }
    seal
  end

  test "an untouched chain holds, says where it ends and that nothing waits" do
    report = verify
    assert_equal [true, nil, within(@agency) { Access::AuditEntry.count }, 0, nil], [report.intact, report.broken_at, report.seq, report.unsealed, report.oldest_unsealed]
  end

  test "a changed, a removed, an exchanged and an inserted entry are found" do
    place = within(@agency) { Access::AuditSeal.joins(:entry).where(ONE).pick(:seq) }
    {
      changed: ["update audit_entries set payload = replace(payload, '\"number\":1', '\"number\":7') where #{ONE}"],
      removed: ["delete from audit_seals where entry_id = #{ENTRY}", "delete from audit_entries where #{ONE}"],
      exchanged: ["update audit_entries set payload = case when #{ONE} then replace(payload, '\"number\":1}', '\"number\":2}') else replace(payload, '\"number\":2}', '\"number\":1}') end
                   where #{ONE} or payload like '%\"number\":2}%'"],
      renumbered: ["update audit_seals set seq = seq + 1000 where seq >= #{place}"],
      linked_to_another: ["update audit_seals set previous = repeat('0', 64) where seq = #{place}"],
      put_before_the_first: ["with entry as (insert into audit_entries (tenant_id, payload) values (#{@agency.id}, '{}') returning id)
                              insert into audit_seals (tenant_id, seq, entry_id, previous, digest) select #{@agency.id}, 0, id, '', '' from entry"],
      inserted: ["update audit_seals set seq = seq + 1000 where seq >= #{place}", "update audit_seals set seq = seq - 999 where seq > 1000",
                 "with entry as (insert into audit_entries (tenant_id, payload) values (#{@agency.id}, '{}') returning id)
                  insert into audit_seals (tenant_id, seq, entry_id, previous, digest)
                  select #{@agency.id}, #{place}, entry.id, s.previous, encode(sha256(convert_to(s.previous || chr(10) || '{}', 'UTF8')), 'hex') from entry, audit_seals s where s.seq = #{place + 1}"]
    }.each do |how, tamper|
      report = as_owner(*tamper)
      # The inserted one fits what stands before it, not what comes after.
      assert_equal [false, { inserted: place + 1, put_before_the_first: 1 }.fetch(how, place)], [report.intact, report.broken_at], how
    end
    assert verify.intact
    assert_raises(PG::ForeignKeyViolation) { as_owner("delete from audit_entries where #{ONE}") }
  end

  test "an entry that was put in beside the chain has no seal, and none is given to it" do
    owner_does do |owner|
      owner.exec("insert into audit_entries (tenant_id, payload) values (#{@agency.id}, '{\"at\":\"2026-01-01T00:00:00.000000Z\"}')")
    end
    seal
    report = verify
    assert_equal [true, 1], [report.intact, report.unsealed]
    assert_operator report.oldest_unsealed, :>, 1.day
  end

  test "a chain whose end was cut off is found with a head that was noted before" do
    head = verify.then { |report| { seq: report.seq, digest: report.digest } }
    append("thing.done", number: 4)
    seal
    assert verify(expected: head).intact
    seals = "delete from audit_seals where seq >= #{head[:seq]}"
    entries = "delete from audit_entries e where not exists (select from audit_seals where entry_id = e.id)"
    assert_equal [true, 2], as_owner(seals).then { |report| [report.intact, report.unsealed] }, "the entries are still there"
    assert_equal [true, 0], as_owner(seals, entries).then { |report| [report.intact, report.unsealed] }, "without a head the end cannot be missed"
    assert_equal [false, head[:seq]], as_owner(seals, entries, expected: head).then { |report| [report.intact, report.broken_at] }
  end

  test "the application itself can neither change nor delete an entry or a seal" do
    [Access::AuditEntry, Access::AuditSeal].each do |table|
      assert_match(/permission denied/, assert_raises(ActiveRecord::StatementInvalid) { within(@agency) { table.update_all(tenant_id: @agency.id) } }.message)
      assert_match(/permission denied/, assert_raises(ActiveRecord::StatementInvalid) { within(@agency) { table.delete_all } }.message)
    end
  end

  test "an approval is found through an index, however long the audit is" do
    Agency.owner.exec("begin")
    Agency.owner.exec("set local app.tenant = '#{@agency.id}'")
    Agency.owner.exec("insert into audit_entries (tenant_id, payload) select #{@agency.id}, json_build_object('action', 'thing.done') from generate_series(1, 5000) n")
    Agency.owner.exec("commit")
    Agency.owner.exec("analyze audit_entries")
    asked = nil
    listen = ->(event) { asked = event.payload if event.payload[:sql].include?("audit_entries") }
    plan = within(@agency) do
      ActiveSupport::Notifications.subscribed(listen, "sql.active_record") { Access::Audit.entries(action: "rulebook.approved") }
      Access::Record.lease_connection.exec_query("explain #{asked[:sql]}", "Explain", asked[:binds]).rows.join("\n")
    end
    assert_match(/Index Scan using index_audit_entries_on_tenant_id_and_action_and_id/, plan)
    assert_match(/Index Cond: .*action = /, plan)
  end

  test "50 transactions of one agency write at once, and none waits for another" do
    writers = Array.new(50) { |number| Held.new(@agency) { append("thread.done", number:) } }
    assert writers.all?(&:written?), "somebody waits for a transaction that is still open"
    late, *others = writers
    others.each(&:commit)
    seal
    assert_equal [true, 0, 49], [verify.intact, verify.unsealed, audit(@agency, "thread.done").size]
    late.commit
    assert_equal 1, verify.unsealed
    seal
    assert_equal [true, 0, 50], [verify.intact, verify.unsealed, audit(@agency, "thread.done").size]
  ensure
    writers&.each(&:commit)
    Access::Record.connection_pool.disconnect!
  end

  test "an entry that commits late is sealed, although later ones have their seal" do
    late = Held.new(@agency) { append("late.done") }
    assert late.written?
    append("early.done")
    seal
    late.commit
    seal
    in_the_chain = within(@agency) { Access::AuditSeal.joins(:entry).order(:seq).last(2).map { |row| JSON.parse(row.entry.payload)["action"] } }
    assert_equal %w[early.done late.done], in_the_chain
    assert_operator within(@agency) { Access::AuditSeal.order(:seq).last(2).map(&:entry_id) }.then { |early, last| early - last }, :>, 0
    assert_equal [true, 0], [verify.intact, verify.unsealed]
  ensure
    late&.commit
  end

  test "two sealers at once make one chain, and the second does not wait" do
    append("thing.done", number: 4)
    first = Held.new(@agency) { seal }
    assert first.written?
    append("thing.done", number: 5)
    assert_operator seconds { assert_equal 0, seal }, :<, 1
    first.commit
    assert_equal 1, seal
    writers = Array.new(3) { |number| Thread.new { own_connection { 20.times { append("thread.done", number:) } } } }
    sealers = Array.new(3) { Thread.new { own_connection { 20.times { seal } } } }
    [*writers, *sealers].each(&:join)
    seal
    assert_equal [true, 0], [verify.intact, verify.unsealed]
  ensure
    first&.commit
  end

  test "a long chain is read in batches, to its end" do
    within(@agency) { (Access::Audit::BATCH + 1).times { |number| Access::Audit.append(@agency.actor, "thing.done", subject: "x/1", number:) } }
    2.times { seal }
    most = 0
    count = ->(event) { most = [most, event.payload[:row_count].to_i].max }
    report = ActiveSupport::Notifications.subscribed(count, "sql.active_record") { verify }
    assert_equal [true, within(@agency) { Access::AuditEntry.count }, Access::Audit::BATCH], [report.intact, report.seq, most]
    last = as_owner("update audit_seals set digest = repeat('0', 64) where seq = #{report.seq}")
    assert_equal report.seq, last.broken_at
  end

  test "the command says what it found, and ends with 1 for a broken chain and for a sealer that stands still" do
    assert_equal [0, true], command
    travel_to(2.minutes.ago) { append("thing.done", number: 4) }
    assert_equal [1, true], command
    seal
    assert_equal [0, true], command
    assert_equal [1, false], as_owner("update audit_entries set payload = replace(payload, '\"number\":1', '\"number\":7') where #{ONE}") { command }
  end

  test "an entry that nobody seals is reported with its age" do
    travel_to(90.seconds.ago) { append("thing.done", number: 4) }
    append("thing.done", number: 5)
    report = verify
    assert_equal [true, 2], [report.intact, report.unsealed]
    assert_in_delta 90, report.oldest_unsealed, 5
  end

  test "the list of work is believed by nobody: what is on it twice is sealed once, and what was taken off is reported" do
    within(@agency) { Access::UnsealedEntry.create!(entry_id: Access::AuditEntry.minimum(:id)) }
    append("thing.done", number: 4)
    seal
    assert_equal [true, 0], [verify.intact, verify.unsealed]
    append("thing.done", number: 5)
    within(@agency) { Access::UnsealedEntry.delete_all }
    seal
    assert_equal 1, verify.unsealed
  end

  private

  def append(action, **) = within(@agency) { Access::Audit.append(@agency.actor, action, subject: "x/1", **) }
  def seal = Access::Audit.seal(@agency.id)
  def verify(**) = within(@agency) { Access::Audit.verify(**) }

  # => how audit:verify ended, and what it said about the chain
  def command
    Rails.application.load_tasks unless Rake::Task.task_defined?("audit:verify")
    status = 0
    said, = capture_io do
      Rake::Task["audit:verify"].execute(Rake::TaskArguments.new([:agency], [@agency.slug]))
    rescue SystemExit => e
      status = e.status
    end
    [status, JSON.parse(said).fetch("intact")]
  end

  def own_connection
    yield
  ensure
    ActiveRecord::Base.connection_handler.clear_active_connections!
  end

  # What an attacker with the owner's password could do, and what `verify` says to it. Undone afterwards.
  def as_owner(*statements, **)
    tables = [Access::AuditEntry, Access::AuditSeal, Access::UnsealedEntry]
    kept = within(@agency) { tables.to_h { |table| [table.table_name, table.order(:id).map { |row| row.attributes.except("action") }] } }
    owner_does { |owner| statements.each { |sql| assert_operator owner.exec(sql).cmd_tuples, :>, 0, sql } }
    block_given? ? yield : verify(**)
  ensure
    owner_does do |owner|
      kept.keys.reverse_each { |table| owner.exec("delete from #{table}") }
      kept.each do |table, rows|
        rows.each { |row| owner.exec_params("insert into #{table} (#{row.keys.join(", ")}) values (#{(1..row.size).map { |n| "$#{n}" }.join(", ")})", row.values) }
      end
    end
  end

  def owner_does
    Agency.owner.transaction do |owner|
      owner.exec("select set_config('app.tenant', '#{@agency.id}', true)")
      yield owner
    end
  end
end
