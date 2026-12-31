# frozen_string_literal: true

module Access
  # The tenants, by the name an agency signs in with.
  module Agencies
    class << self
      def id_of(slug) = Tenant.where(slug: slug.to_s).pick(:id)

      # Opens an agency with one licensed person and one agent. Only the owner of the tables may do that. The password and
      # the secret are made here, handed back once and stored as hashes.
      def open(slug, states:, lines:, carriers:, max_premium:)
        password = SecureRandom.base58(16)
        secret = SecureRandom.base58(32)
        email = "ana@#{slug}.example"
        Record.transaction do
          tenant = Tenant.create!(slug:, name: slug.capitalize)
          Tenancy.within(tenant.id) do
            user = User.create!(email:, name: "Ana", password:)
            states.product(lines) { |state, line| Licence.create!(user_id: user.id, state:, line:, number: "#{state}-#{line}-1", expires_on: 2.years.from_now) }
            carriers.each { |carrier| Appointment.create!(carrier:) }
            carriers.product(lines) { |carrier, line| BindingAuthority.create!(carrier:, line:, max_premium:) }
            Agent.create!(client_id: "quoting-agent", name: "Quoting agent", secret_digest: Agent.digest(secret), scopes: Actor::AGENT_SCOPES)
          end
        end
        { agency: slug, email:, password:, agent: "quoting-agent", agent_secret: secret }
      end
    end
  end
end
