# frozen_string_literal: true

module Access
  # A person who signed in with a password. Only such a session can lead to a bind.
  module Sessions
    LIFE = 8.hours
    NOBODY = BCrypt::Password.create("nobody", cost: Rails.env.test? ? BCrypt::Engine::MIN_COST : BCrypt::Engine.cost)

    class << self
      # => [Actor, token] or nil. The token is stored as a hash only.
      def sign_in(agency:, email:, password:)
        tenant = Tenant.find_by(slug: agency.to_s)
        # The same work for an unknown agency or address, so that the time of the answer tells nothing.
        return refuse(password) unless tenant

        Tenancy.within(tenant.id) do
          user = User.find_by(email: email.to_s.strip.downcase)
          next refuse(password) unless user
          next unless user.authenticate(password.to_s)

          token = SecureRandom.urlsafe_base64(32)
          session = Session.create!(user_id: user.id, token_digest: digest(token), expires_at: LIFE.from_now)
          actor = actor_for(session)
          Audit.append(actor, "session.opened", subject: "session/#{session.id}")
          [actor, token]
        end
      end

      def resume(tenant_id, token)
        return if tenant_id.nil? || token.blank?

        Tenancy.within(tenant_id) do
          session = Session.live.find_by(token_digest: digest(token))
          session && actor_for(session)
        end
      end

      def sign_out(actor)
        Tenancy.within(actor.tenant_id) { Session.where(id: actor.session_id).update_all(revoked_at: Time.current) }
      end

      # Asked again at the moment that counts: a token outlives the session it came from.
      def live?(actor)
        Tenancy.within(actor.tenant_id) { Session.live.exists?(id: actor.session_id, user_id: actor.user_id) }
      end

      private

      def actor_for(session)
        Actor.new(tenant_id: session.tenant_id, user_id: session.user_id, agent: nil, session_id: session.id, scopes: Actor::SCOPES)
      end

      def digest(token) = Digest::SHA256.hexdigest(token)

      def refuse(password)
        NOBODY.is_password?(password.to_s)
        nil
      end
    end
  end
end
