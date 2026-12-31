# frozen_string_literal: true

module Access
  # RFC 8693: an agent hands in the token of a person who named it, and gets a weaker one that says both names:
  # `sub` the person, `act` the agent. It is delegation, never impersonation. The right to bind cannot be had here.
  module TokenExchange
    GRANT = "urn:ietf:params:oauth:grant-type:token-exchange"
    ACCESS_TOKEN = "urn:ietf:params:oauth:token-type:access_token"

    # The errors of RFC 6749, 5.2 and RFC 8693, 2.2.2.
    class Error < StandardError
      attr_reader :code

      def initialize(code, message)
        @code = code
        super(message)
      end
    end

    class << self
      def call(params, client_id:, client_secret:)
        raise Error.new("unsupported_grant_type", "Only token exchange is offered.") unless params["grant_type"] == GRANT
        raise Error.new("invalid_request", "subject_token_type has to be an access token.") unless params["subject_token_type"] == ACCESS_TOKEN
        raise Error.new("invalid_request", "The authenticated client is the actor.") if params["actor_token"]
        raise Error.new("invalid_target", "The audience has to be #{Tokens::AUDIENCES[:v2]}.") unless params["audience"] == Tokens::AUDIENCES[:v2]

        claims = subject(params["subject_token"])
        person = Tokens.actor_from(claims)
        Tenancy.within(person.tenant_id) do
          agent = Agent.authenticated(client_id, client_secret) || raise(Error.new("invalid_client", "Unknown client."))
          unless claims.dig("may_act", "sub") == agent.client_id
            raise Error.new("invalid_grant", "The person did not name this agent.")
          end
          raise Error.new("invalid_grant", "The person's session has ended.") unless Sessions.live?(person)

          grant(person, agent, params["scope"])
        end
      end

      private

      def subject(token)
        claims = Tokens.claims(token, audience: :agents)
        raise Error.new("invalid_grant", "A token of an agent cannot be exchanged again.") if claims.key?("act")

        claims
      rescue Refused
        raise Error.new("invalid_grant", "The subject token is not valid.")
      end

      def grant(person, agent, scope)
        asked = scope.to_s.split
        allowed = agent.scopes & Actor::AGENT_SCOPES & person.scopes
        raise Error.new("invalid_scope", "Name the scopes that are needed.") if asked.empty?
        raise Error.new("invalid_scope", "Not allowed for this agent: #{(asked - allowed).join(" ")}.") if (asked - allowed).any?

        actor = person.with(agent: agent.client_id, scopes: asked)
        Audit.append(actor, "token.exchanged", subject: "agent/#{agent.id}", scopes: asked)
        { access_token: Tokens.for_agent(actor, audience: :v2), issued_token_type: ACCESS_TOKEN, token_type: "Bearer",
          expires_in: Tokens::AGENT_LIFE.to_i, scope: asked.join(" ") }
      end
    end
  end
end
