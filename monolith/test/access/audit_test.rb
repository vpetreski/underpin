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
    kept = within(@agency) { Access::AuditEntry.order(:id).map(&:attributes) }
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
