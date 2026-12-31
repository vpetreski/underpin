# frozen_string_literal: true

module Policies
  module Register
    def self.find(actor, id)
      actor.allow!("policies:read")
      Access::Tenancy.within(actor.tenant_id) do
        row = PolicyRow.find_by(id:) || raise(Access::Refused.new(:not_found, :policy_unknown, "There is no such policy."))
        Policy.of(row)
      end
    end

    def self.for_application(actor, application_id)
      actor.allow!("policies:read")
      Access::Tenancy.within(actor.tenant_id) { PolicyRow.find_by(application_id:)&.then { |row| Policy.of(row) } }
    end
  end
end
