# frozen_string_literal: true

module Access
  # Signed tokens for the two API versions and for the agents' server: one audience, few scopes, minutes of life.
  module Tokens
    ISSUER = "https://underpin.example"
    AUDIENCES = { v1: "underpin:v1", v2: "underpin:v2", agents: ENV.fetch("AGENTS_URL", "http://localhost:7580/mcp") }.freeze
    PERSON_LIFE = 10.minutes
    AGENT_LIFE = 5.minutes
    ALGORITHM = "ES256"

    class << self
      # For the web app of a signed-in person. `agent` names the one agent that may later act with it (may_act). Such a token
      # leaves the person's hands, so it is for the agents' server only: it opens neither API and never had the right to bind.
      def for_person(actor, audience:, agent: nil, scopes: nil)
        raise Refused.new(:forbidden, :agent_refused, "An agent cannot get a person's token.") if actor.agent?
        raise Refused.new(:invalid, :audience_invalid, "A token names an agent when it is for the agents' server, and only then.") unless agent.nil? == (audience != :agents)

        allowed = agent ? actor.scopes & Actor::AGENT_SCOPES : actor.scopes
        scopes ||= allowed
        raise Refused.new(:invalid, :scope_invalid, "Not to be had here: #{(scopes - allowed).join(" ")}.") if scopes.empty? || (scopes - allowed).any?

        claims = { scope: scopes.join(" ") }
        claims[:may_act] = { sub: agent } if agent
        issue(actor, audience, PERSON_LIFE, claims)
      end

      def for_agent(actor, audience:)
        issue(actor, audience, AGENT_LIFE, scope: actor.scopes.join(" "), act: { sub: actor.agent })
      end

      # => Actor. Raises Refused for anything that is not a token of ours, for this door, still alive.
      def verify(token, audience:)
        actor_from(claims(token, audience:))
      end

      def claims(token, audience:)
        payload, = JWT.decode(token.to_s, key, true, algorithm: ALGORITHM, iss: ISSUER, verify_iss: true,
                              aud: AUDIENCES.fetch(audience), verify_aud: true, required_claims: %w[exp sub sid tenant])
        payload
      rescue JWT::DecodeError
        raise Refused.new(:unauthenticated, :token_invalid, "The token is not valid here.")
      end

      # Only the outermost `act` counts: earlier actors are a note, never a right (RFC 8693, 4.1).
      def actor_from(claims)
        Actor.new(tenant_id: claims["tenant"], user_id: Integer(claims["sub"]), agent: claims.key?("act") ? claims.dig("act", "sub").to_s : nil,
                  session_id: claims["sid"], scopes: claims["scope"].to_s.split)
      end

      def issue(actor, audience, life, claims)
        now = Time.current.to_i
        JWT.encode({ iss: ISSUER, aud: AUDIENCES.fetch(audience), sub: actor.user_id.to_s, tenant: actor.tenant_id, sid: actor.session_id,
                     iat: now, exp: now + life.to_i, jti: SecureRandom.uuid, **claims }, key, ALGORITHM)
      end

      private

      # The key is given by the environment. Outside production a process without one makes its own at start.
      def key
        @key ||= if ENV["TOKEN_SIGNING_KEY"].present?
          OpenSSL::PKey::EC.new(ENV["TOKEN_SIGNING_KEY"])
        elsif Rails.env.production?
          raise "TOKEN_SIGNING_KEY is missing"
        else
          OpenSSL::PKey::EC.generate("prime256v1")
        end
      end
    end
  end
end
