# frozen_string_literal: true

require "test_helper"

class RolesTest < ActiveSupport::TestCase
  setup { @agency = make_agency }

  test "a role is for a person who holds it and is signed in now" do
    assert_nil Access::Roles.require!(operator(@agency), "operator")
    assert_refused(:role_missing) { Access::Roles.require!(operator(@agency), "rules_approver") }
    assert_refused(:role_missing) { Access::Roles.require!(@agency.actor, "operator") }
    assert_refused(:agent_has_no_role) { Access::Roles.require!(operator(@agency).with(agent: @agency.client_id), "operator") }
    refute Access::Roles.held?(operator(@agency).with(agent: @agency.client_id), "operator")
    Access::Sessions.sign_out(operator(@agency))
    assert_refused(:session_ended) { Access::Roles.require!(operator(@agency), "operator") }
  end

  test "a role in one agency is none in another" do
    assert_refused(:session_ended) { Access::Roles.require!(operator(@agency).with(tenant_id: make_agency.id), "operator") }
  end

  test "the application itself can give nobody a role" do
    assert_raises(ActiveRecord::StatementInvalid) { within(@agency) { Access::User.update_all(roles: ["operator"]) } }
    assert_raises(ActiveRecord::StatementInvalid) { within(@agency) { Access::User.create!(email: "eve@x.example", name: "Eve", password: "x", roles: ["operator"]) } }
  end
end
