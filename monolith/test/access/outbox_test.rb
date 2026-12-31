# frozen_string_literal: true

require "test_helper"

class OutboxTest < ActiveSupport::TestCase
  module QueueDown
    def self.perform_later(*) = raise(ActiveRecord::ConnectionNotEstablished)
  end

  setup { @agency = make_agency }

  test "no commit, no event; commit, event" do
    assert_raises(RuntimeError) { within(@agency) { Access::Outbox.add("policy.bound", policy_id: 1) && raise("boom") } }
    assert_equal 0, relay
    within(@agency) { Access::Outbox.add("policy.bound", policy_id: 1) }
    assert_enqueued_with(job: Policies::IssueJob, args: [@agency.id, { "policy_id" => 1 }]) { assert_equal 1, relay }
    assert_equal 0, relay
  end

  test "when the queue is down the event stays and is handed over later" do
    within(@agency) { Access::Outbox.add("policy.bound", policy_id: 1) }
    routes = Access::Outbox.instance_variable_get(:@routes)
    Access::Outbox.routes = routes.merge("policy.bound" => "OutboxTest::QueueDown")
    assert_raises(ActiveRecord::ConnectionNotEstablished) { relay }
    Access::Outbox.routes = routes
    assert_equal 1, relay
  end

  test "an event nobody listens to is a mistake at once" do
    assert_raises(ArgumentError) { within(@agency) { Access::Outbox.add("nobody.knows") } }
  end

  test "a job that is handed over twice does its work once" do
    policy = bind(@agency, make_quotes(@agency, make_application(@agency)).fetch("larkmoor"))
    2.times { Policies::IssueJob.perform_now(@agency.id, { "policy_id" => policy.id }) }
    assert_equal 1, audit(@agency, "policy.issued").size
    assert_equal "issued", Policies::Register.find(@agency.actor, policy.id).status
  end

  private

  def relay = Access::Outbox.relay(@agency.id)
end
