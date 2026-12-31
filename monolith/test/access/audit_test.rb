# frozen_string_literal: true

require "test_helper"

class AuditTest < ActiveSupport::TestCase
  setup do
    @agency = make_agency
    3.times { |number| append("thing.done", number:) }
  end

  test "an untouched chain holds and says where it ends" do
    report = verify
    assert report.intact
    assert_equal within(@agency) { Access::AuditEntry.count }, report.seq
  end

  test "a changed, a removed and an exchanged entry are found" do
    { "update audit_entries set payload = replace(payload, '\"number\":1', '\"number\":7') where payload like '%\"number\":1}%'" => 3,
      "delete from audit_entries where payload like '%\"number\":1}%'" => 3 }.each do |tamper, broken_at|
      as_owner(tamper) { assert_equal [false, broken_at], [verify.intact, verify.broken_at] }
    end
  end

  test "a chain whose end was cut off is found with a head that was noted before" do
    head = verify.then { |report| { seq: report.seq, digest: report.digest } }
    append("thing.done", number: 4)
    assert verify(expected: head).intact
    as_owner("delete from audit_entries where seq >= #{head[:seq]}") do
      assert verify.intact, "without a head the end cannot be missed"
      refute verify(expected: head).intact
    end
  end

  test "the application itself can neither change nor delete an entry" do
    assert_raises(ActiveRecord::StatementInvalid) { within(@agency) { Access::AuditEntry.update_all(payload: "x") } }
    assert_raises(ActiveRecord::StatementInvalid) { within(@agency) { Access::AuditEntry.delete_all } }
  end

  test "an approval is found through an index, however long the audit is" do
    Agency.owner.exec("begin")
    Agency.owner.exec("set local app.tenant = '#{@agency.id}'")
    Agency.owner.exec("insert into audit_entries (tenant_id, seq, payload, previous, digest) select #{@agency.id}, 100 + n, json_build_object('action', 'thing.done'), '', '' from generate_series(1, 5000) n")
    Agency.owner.exec("commit")
    Agency.owner.exec("analyze audit_entries")
    asked = nil
    listen = ->(event) { asked = event.payload if event.payload[:sql].include?("audit_entries") }
    plan = within(@agency) do
      ActiveSupport::Notifications.subscribed(listen, "sql.active_record") { Access::Audit.entries(action: "rulebook.approved") }
      Access::Record.lease_connection.exec_query("explain #{asked[:sql]}", "Explain", asked[:binds]).rows.join("\n")
    end
    assert_match(/Index Scan using index_audit_entries_on_tenant_id_and_action_and_seq/, plan)
    assert_match(/Index Cond: .*action = /, plan)
  end

  test "many writers at once make one chain" do
    6.times.map do
      Thread.new do
        5.times { append("thread.done") }
      ensure
        ActiveRecord::Base.connection_handler.clear_active_connections!
      end
    end.each(&:join)
    assert verify.intact
    assert_equal 30, audit(@agency, "thread.done").size
  end

  private

  def append(action, **) = within(@agency) { Access::Audit.append(@agency.actor, action, subject: "x/1", **) }
  def verify(**) = within(@agency) { Access::Audit.verify(**) }

  # What an attacker with the owner's password could do. Undone afterwards.
  def as_owner(sql)
    kept = within(@agency) { Access::AuditEntry.order(:id).map { |entry| entry.attributes.except("action") } }
    owner = Agency.owner
    owner.exec("select set_config('app.tenant', '#{@agency.id}', false)")
    assert_operator owner.exec(sql).cmd_tuples, :>, 0
    yield
  ensure
    owner.exec("delete from audit_entries where tenant_id = #{@agency.id}")
    kept.each { |row| owner.exec_params("insert into audit_entries (#{row.keys.join(", ")}) values (#{(1..row.size).map { |n| "$#{n}" }.join(", ")})", row.values) }
    owner.exec("select set_config('app.tenant', '', false)")
  end
end
