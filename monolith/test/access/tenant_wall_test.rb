# frozen_string_literal: true

require "test_helper"

# One agency must never see another one, also through a connection that served the other a moment ago.
class TenantWallTest < ActiveSupport::TestCase
  # Names of agencies, and counters without a tenant. A new table without a wall has to be added here, in a review.
  OPEN = %w[ar_internal_metadata schema_migrations shadow_tallies tenants].freeze

  setup do
    @one = make_agency
    @two = make_agency
    @application = make_application(@one)
  end

  test "a pooled connection forgets the agency it served" do
    on_one_connection do |connection|
      seen = ->(&) { connection.select_value("select count(*) from applications") }
      served = Access::Tenancy.within(@one.id) { [backend(connection), seen.call] }
      nobody = [backend(connection), seen.call]
      other = Access::Tenancy.within(@two.id) { [backend(connection), seen.call] }

      assert_equal 1, [served, nobody, other].map(&:first).uniq.size, "the test needs one connection for all three"
      assert_equal [1, 0, 0], [served, nobody, other].map(&:last)
    end
  end

  test "the query cache of a request forgets the agency as well" do
    ActiveRecord::Base.cache do
      counts = [@one, nil, @two, @one].map { |agency| agency ? Access::Tenancy.within(agency.id) { Intake::Submission.count } : Intake::Submission.count }
      assert_equal [1, 0, 0, 1], counts
    end
  end

  test "a transaction that fails leaves no agency behind" do
    on_one_connection do |connection|
      assert_raises(RuntimeError) { Access::Tenancy.within(@one.id) { raise "boom" } }
      assert_nil Access::Tenancy.current
      assert_equal 0, connection.select_value("select count(*) from applications")
    end
  end

  test "many threads on few connections each see only their own agency" do
    agencies = [@one, @two]
    wrong = Queue.new
    8.times.map do |number|
      Thread.new do
        agency = agencies[number % 2]
        25.times do
          seen = Access::Tenancy.within(agency.id) { Access::User.pluck(:tenant_id) }
          wrong << seen unless seen.uniq == [agency.id]
        end
      ensure
        ActiveRecord::Base.connection_handler.clear_active_connections!
      end
    end.each(&:join)
    assert_empty wrong
  end

  test "every table is behind the wall, the owner too, and answers nobody without an agency" do
    connection = Access::Record.lease_connection
    tables = connection.select_rows("select relname, relrowsecurity, relforcerowsecurity, pg_get_userbyid(relowner) from pg_class where relkind in ('r', 'p') and relnamespace = 'public'::regnamespace")
    walled = tables.reject { |name, *| OPEN.include?(name) }

    assert_equal OPEN, (tables - walled).map(&:first).sort
    assert_equal 18, walled.size
    walled.each do |name, row_security, forced, owner|
      assert row_security && forced, "#{name} has no forced row-level security"
      assert_equal "underpin_owner", owner
      assert_equal 0, connection.select_value("select count(*) from #{connection.quote_table_name(name)}"), name
    end
  end

  test "an error of one agency stops no other one, and the job fails all the same" do
    broken, next_one = make_agency, make_agency
    seen = []
    error = assert_raises(RuntimeError) { Access::Tenancy.each_tenant_id { |id| seen << id; raise "broken" if id == broken.id } }
    assert_equal "broken", error.message
    assert_includes seen, next_one.id
  end

  test "there is no view that could go around the wall" do
    assert_equal 0, Access::Record.lease_connection.select_value("select count(*) from pg_class where relkind in ('v', 'm') and relnamespace = 'public'::regnamespace")
  end

  test "the application is neither owner nor superuser and cannot step around the wall" do
    role = Access::Record.lease_connection.select_one("select rolname, rolsuper, rolbypassrls, rolcreaterole from pg_roles where rolname = current_user")
    assert_equal({ "rolname" => "underpin_app", "rolsuper" => false, "rolbypassrls" => false, "rolcreaterole" => false }, role)
  end

  test "nobody writes a row for another agency, or points at one" do
    assert_raises(ActiveRecord::StatementInvalid) { within(@two) { Access::Appointment.create!(tenant_id: @one.id, carrier: "x") } }
    assert_raises(ActiveRecord::InvalidForeignKey) do
      within(@two) do
        Quoting::QuoteRequest.create!(application_id: @application.id, application_version: 1, carrier: "larkmoor", reference: "r", cover_limit: 1, deductible: 1, status: "new")
      end
    end
  end

  test "one transaction belongs to one agency" do
    assert_raises(Access::Tenancy::Crossed) { within(@one) { within(@two) { flunk } } }
  end

  test "another agency's application, quote and policy do not exist" do
    quote = make_quotes(@one, @application).fetch("larkmoor")
    policy = bind(@one, quote)
    assert_refused(:application_unknown) { Intake::Applications.find(@two.actor, @application.id) }
    assert_refused(:application_unknown) { Intake::Applications.change(@two.actor, @application.id, revenue: 1) }
    assert_refused(:quote_unknown) { Quoting::Quotes.find(@two.actor, quote.id) }
    assert_refused(:quote_unknown) { bind(@two, quote) }
    assert_refused(:policy_unknown) { Policies::Register.find(@two.actor, policy.id) }
  end

  private

  def on_one_connection(&) = Access::Record.with_connection(&)
  def backend(connection) = connection.select_value("select pg_backend_pid()")
end
