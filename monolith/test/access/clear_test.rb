# frozen_string_literal: true

require "test_helper"

class ClearTest < ActiveSupport::TestCase
  test "after 30 days a done event, a key and an ended session go; what is younger or not done stays" do
    agency = make_agency
    within(agency) do
      { 31 => "old", 29 => "young" }.each do |days, name|
        at = days.days.ago
        Access::OutboxEvent.create!(topic: name, payload: {}, created_at: at, published_at: at)
        Access::OutboxEvent.create!(topic: "#{name}, not done", payload: {}, created_at: at)
        Access::IdempotencyKey.create!(user_id: agency.actor.user_id, key: name, fingerprint: "f", created_at: at)
        Access::Session.create!(user_id: agency.actor.user_id, token_digest: name, expires_at: at)
      end
    end
    Access::ClearJob.perform_now
    within(agency) do
      assert_equal ["old, not done", "young", "young, not done"], Access::OutboxEvent.pluck(:topic).sort
      assert_equal ["young"], Access::IdempotencyKey.pluck(:key)
      assert_equal [false, true, true], [Access::Session.exists?(token_digest: "old"), Access::Session.exists?(token_digest: "young"), Access::Session.exists?(id: agency.actor.session_id)]
      Access::OutboxEvent.delete_all # nobody listens to these topics, and the jobs of the smoke run read this database too
    end
  end
end
