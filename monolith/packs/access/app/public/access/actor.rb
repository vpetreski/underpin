# frozen_string_literal: true

module Access
  # Who is asking: always a person, sometimes through an agent.
  class Actor < Data.define(:tenant_id, :user_id, :agent, :session_id, :scopes)
    AGENT_SCOPES = %w[applications:read applications:write quotes:read quotes:run policies:read].freeze
    BIND = "policies:bind"
    SCOPES = [*AGENT_SCOPES, BIND].freeze

    def agent? = !agent.nil?

    def allow!(scope)
      raise ArgumentError, "no such scope" unless SCOPES.include?(scope)
      raise Refused.new(:forbidden, :scope_missing, "This needs the scope #{scope}.") unless scopes.include?(scope)
    end
  end
end
