# frozen_string_literal: true

require "test_helper"

class BindTest < ActiveSupport::TestCase
  setup do
    @agency = make_agency
    @application = make_application(@agency)
    @quotes = make_quotes(@agency, @application)
    @quote = @quotes.fetch("larkmoor")
  end

  test "two binds of one quote at the same time make one policy" do
    confirmation = confirm(@agency, @quote)
    policies = at_once(4) { bind(@agency, @quote, confirmation:) }
    assert_equal 1, policies.map(&:id).uniq.size
    assert_equal 1, audit(@agency, "policy.bound").size
  end

  test "two quotes of one application at the same time: the second waits for the first and is refused" do
    first, second = @quotes.values_at("larkmoor", "fennimoor")
    bound = Queue.new
    slow = Thread.new do
      within(@agency) do
        bind(@agency, first)
        bound << 1
        sleep 0.3 # bound, and not yet committed
      end
    ensure
      ActiveRecord::Base.connection_handler.clear_active_connections!
    end
    bound.pop
    assert_refused(:application_bound) { bind(@agency, second) }
    slow.join
    assert_equal [first.id], within(@agency) { Policies::PolicyRow.pluck(:quote_id) }
  end

  test "the database itself keeps a second policy out" do
    policy = bind(@agency, @quote)
    row = within(@agency) { Policies::PolicyRow.find(policy.id).attributes.except("id") }
    assert_raises(ActiveRecord::RecordNotUnique) { within(@agency) { Policies::PolicyRow.create!(row.merge("quote_id" => @quotes["fennimoor"].id)) } }
  end

  test "binding again gives the same policy, also with a confirmation that has run out" do
    confirmation = confirm(@agency, @quote)
    first = bind(@agency, @quote, confirmation:)
    travel(20.minutes) { assert_equal first.id, bind(@agency, @quote, confirmation:).id }
  end

  test "an agent cannot bind, not even with every scope and a confirmation" do
    agent = agent_of(@agency, scopes: Access::Actor::SCOPES)
    assert_refused(:agent_cannot_bind) { bind(@agency, @quote, actor: agent) }
    assert_equal [@agency.client_id], audit(@agency, "policy.bind.refused").map { |entry| entry["act"] }
  end

  test "a token without the scope, and one whose session ended, cannot bind" do
    assert_refused(:scope_missing) { bind(@agency, @quote, actor: @agency.actor.with(scopes: Access::Actor::AGENT_SCOPES)) }
    Access::Sessions.sign_out(@agency.actor)
    assert_refused(:session_ended) { bind(@agency, @quote) }
  end

  test "nothing is bound without a confirmation from this session" do
    assert_refused(:confirmation_missing) { bind(@agency, @quote, confirmation: nil) }
    assert_refused(:confirmation_missing) { bind(@agency, @quote, confirmation: "made up") }
    elsewhere, = Access::Sessions.sign_in(agency: @agency.slug, email: @agency.email, password: Agency::PASSWORD)
    assert_refused(:confirmation_of_another) { bind(@agency, @quote, confirmation: Policies::Confirmation.issue(elsewhere, @quote)) }
    confirmation = confirm(@agency, @quote)
    travel(11.minutes) { assert_refused(:confirmation_missing) { bind(@agency, @quote, confirmation:) } }
  end

  test "a quote that changed after the person looked is not bound" do
    { premium: @quote.premium + 1, version: 2, cover_limit: 2_000_000, deductible: 5_000, expires_at: 3.days.from_now }.each do |field, value|
      confirmation = confirm(@agency, @quote)
      before = @quote.public_send(field)
      change_quote(field => value)
      assert_refused(:quote_changed) { bind(@agency, @quote, confirmation:) }
      change_quote(field => before)
    end
    assert bind(@agency, @quotes["larkmoor"])
  end

  test "a correction by the carrier needs a new look" do
    confirmation = confirm(@agency, @quote)
    request = within(@agency) { Quoting::QuoteRequest.find_by!(carrier: "larkmoor").id }
    answer = Quoting::SimulatedCarriers::CarrierAnswer.new(id: "Q", revision: 2, premium: @quote.premium + 100)
    assert_equal :stored, Quoting::RecordCarrierAnswer.call(@agency.id, request, answer)
    assert_refused(:quote_changed) { bind(@agency, @quote, confirmation:) }
    assert_equal @quote.premium + 100, bind(@agency, quotes_of(@agency, @application).fetch("larkmoor")).premium
  end

  test "referred, outdated and expired quotes cannot be bound" do
    Quoting::Engines.legacy = ->(_facts) { { outcome: :refer, field: nil, reason: :surplus_lines } }
    referred = make_quotes(@agency, make_application(@agency)).fetch("dunmarrow")
    assert_refused(:quote_not_bindable) { bind(@agency, referred) }
    travel(31.days) do
      again, = Access::Sessions.sign_in(agency: @agency.slug, email: @agency.email, password: Agency::PASSWORD)
      assert_refused(:quote_expired) { bind(@agency, @quote, actor: again, confirmation: Policies::Confirmation.issue(again, @quote)) }
    end
    change_quote(effective_on: Date.yesterday)
    assert_refused(:effective_date_passed) { bind(@agency, @quote) }
    Intake::Applications.change(@agency.actor, @application.id, revenue: 900_000)
    assert_refused(:quote_outdated) { bind(@agency, @quote) }
  end

  test "license, appointment and binding authority are three different things" do
    { license_missing: { licenses: [%w[NY gl]] }, appointment_missing: {}, binding_authority_missing: { authority: nil },
      binding_authority_exceeded: { authority: 100 } }.each do |code, options|
      agency = make_agency(**options.except(:licenses))
      quote = make_quotes(agency, make_application(agency)).fetch("larkmoor")
      within(agency) { Access::License.where(line: "bop").update_all(expires_on: Date.yesterday) } if code == :license_missing
      within(agency) { Access::Appointment.where(carrier: "larkmoor").update_all(ends_on: Date.yesterday) } if code == :appointment_missing
      assert_refused(code) { bind(agency, quote) }
    end
  end

  test "a bound application does not change any more, and the policy is issued later" do
    policy = bind(@agency, @quote)
    assert_equal "bound", policy.status
    assert_refused(:application_closed) { Intake::Applications.change(@agency.actor, @application.id, revenue: 1) }
    assert_refused(:application_closed) { make_quotes(@agency, @application) }
    run_outbox(@agency)
    assert_equal ["issued", format("LAR-%08d", policy.id)], Policies::Register.find(@agency.actor, policy.id).then { |issued| [issued.status, issued.policy_number] }
    Access::Audit.seal(@agency.id)
    assert_equal [true, 0], within(@agency) { Access::Audit.verify }.then { |report| [report.intact, report.unsealed] }
  end

  test "a policy whose job was lost is issued after a while, once" do
    policy = bind(@agency, @quote)
    Access::Outbox.relay(@agency.id)
    clear_enqueued_jobs
    Policies::IssueAgainJob.perform_now
    assert_equal 0, Access::Outbox.relay(@agency.id), "a retry may still be on its way"

    within(@agency) { Policies::PolicyRow.update_all(updated_at: 16.minutes.ago) }
    2.times { Policies::IssueAgainJob.perform_now }
    assert_equal 1, within(@agency) { Access::OutboxEvent.where(published_at: nil).count }
    run_outbox(@agency)
    assert_equal ["issued", 1], [Policies::Register.find(@agency.actor, policy.id).status, audit(@agency, "policy.issued").size]
  end

  private

  def change_quote(changes) = within(@agency) { Quoting::QuoteRow.where(id: @quote.id).update_all(changes) }

  def at_once(count)
    gate = Queue.new
    threads = count.times.map do
      Thread.new do
        gate.pop
        yield
      ensure
        ActiveRecord::Base.connection_handler.clear_active_connections!
      end
    end
    count.times { gate << 1 }
    threads.map(&:value)
  end
end
