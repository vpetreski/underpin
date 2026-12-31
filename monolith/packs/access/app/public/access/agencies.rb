# frozen_string_literal: true

module Access
  # The tenants, by the name an agency signs in with.
  module Agencies
    class << self
      def id_of(slug) = Tenant.where(slug: slug.to_s).pick(:id)

      # Opens an agency with a licensed person, an operator, somebody who approves rules, and one agent. Only the owner of
      # the tables may do that. The passwords are made here, handed back once and stored as hashes. An agent that works for
      # several agencies brings its secret; each of them can turn it off.
      def open(slug, states:, lines:, carriers:, max_premium:, agent_secret: nil)
        secret = agent_secret || SecureRandom.base58(32)
        ana, omar, rosa = %w[ana omar rosa].map { |name| { email: "#{name}@#{slug}.example", password: SecureRandom.base58(16) } }
        Record.transaction do
          tenant = Tenant.create!(slug:, name: slug.capitalize)
          Tenancy.within(tenant.id) do
            user = User.create!(name: "Ana", **ana)
            User.create!(name: "Omar", roles: [Roles::OPERATOR], **omar)
            User.create!(name: "Rosa", roles: [Roles::RULES_APPROVER], **rosa)
            states.product(lines) { |state, line| Licence.create!(user_id: user.id, state:, line:, number: "#{state}-#{line}-1", expires_on: 2.years.from_now) }
            carriers.each { |carrier| Appointment.create!(carrier:) }
            carriers.product(lines) { |carrier, line| BindingAuthority.create!(carrier:, line:, max_premium:) }
            Agent.create!(client_id: "quoting-agent", name: "Quoting agent", secret_digest: Agent.digest(secret), scopes: Actor::AGENT_SCOPES)
          end
        end
        { agency: slug, **ana, operator: omar, rules_approver: rosa, agent: "quoting-agent", agent_secret: secret }
      end
    end
  end
end
