# frozen_string_literal: true

module Access
  # What a person may do with the rules themselves. Only the owner of the tables gives a role, and only people have one:
  # an agent that acts for an operator is no operator.
  module Roles
    OPERATOR = "operator"
    RULES_APPROVER = "rules_approver"

    class << self
      def held?(actor, role)
        return false if actor.agent?

        Tenancy.within(actor.tenant_id) { User.where(id: actor.user_id).exists?(["? = any(roles)", role]) }
      end

      def require!(actor, role)
        raise Refused.new(:forbidden, :agent_has_no_role, "A person has to do this.") if actor.agent?
        raise Refused.new(:unauthenticated, :session_ended, "Sign in again.") unless Sessions.live?(actor)
        raise Refused.new(:forbidden, :role_missing, "This needs the role #{role}.") unless held?(actor, role)
      end
    end
  end
end
