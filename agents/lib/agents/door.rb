# frozen_string_literal: true

module Agents
  # Stands before the MCP server. It looks at the person's token and exchanges it for one that can do what the called tool
  # needs. The tool gets that one. The person's token does not come past this place.
  #
  # The name of the tool is read from the header `Mcp-Name`. The server behind the door refuses a call whose header and body
  # differ, so a small name outside cannot open a big tool inside.
  class Door
    OAuth = MCP::Server::OAuth
    METHODS = %w[tools/call tools/list server/discover].freeze

    def initialize(app, verifier:, metadata:, monolith:, log:)
      @app = app
      @authenticator = OAuth::Authenticator.new(token_verifier: verifier, resource_metadata: metadata)
      @monolith = monolith
      @log = log
    end

    def call(env)
      return @app.call(env) unless env["REQUEST_METHOD"] == "POST" # GET and DELETE have had no meaning since this revision

      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      method = env["HTTP_MCP_METHOD"]
      tool = env["HTTP_MCP_NAME"] if method == "tools/call" && Tools::SCOPES.key?(env["HTTP_MCP_NAME"])
      answer = wrong_version(env["HTTP_MCP_PROTOCOL_VERSION"]) || enter(env, tool)
      # No arguments and no names: they belong to an applicant.
      @log.puts JSON.generate(method: METHODS.include?(method) ? method : "other", tool:, status: answer.first, ms: ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round)
      answer
    end

    private

    def enter(env, tool)
      person = @authenticator.authenticate(env)
      env.delete("HTTP_AUTHORIZATION")
      env[OAuth::ENV_KEY] = OAuth::AccessToken.new(token: tool && exchanged(person, tool), subject: person.subject, issuer: person.issuer, claims: { "sid" => person.claims["sid"] })
      @app.call(env)
    rescue OAuth::Error => e
      @authenticator.challenge_response(e)
    rescue Monolith::Refused => e
      # The agency turned this agent off, or this server holds the wrong secret. Another token would not help.
      e.code == "slow_down" ? plain(429, e.code, e.message, "retry-after" => "60") : plain(403, "access_denied", "The agency does not let this agent in.")
    rescue Monolith::Silent
      plain(503, "temporarily_unavailable", "The system behind this server does not answer. Nothing was done.")
    end

    def exchanged(person, tool)
      @monolith.exchange(person.token, Tools::SCOPES.fetch(tool))
    rescue Monolith::Refused => e
      case e.code
      when "invalid_grant" then raise OAuth::InvalidTokenError, e.message
      when "invalid_scope" then raise OAuth::InsufficientScopeError.new("The person did not give this agent what #{tool} needs", required_scopes: Tools::SCOPES.fetch(tool))
      else raise
      end
    end

    # Only one revision is spoken here. The older ones know sessions, and this server has none.
    def wrong_version(asked)
      return if asked == VERSION

      code, message, data = if asked.to_s.empty?
        [MCP::ErrorCodes::HEADER_MISMATCH, "Header mismatch: MCP-Protocol-Version is missing", {}]
      else
        [MCP::ErrorCodes::UNSUPPORTED_PROTOCOL_VERSION, "Unsupported protocol version", { data: { supported: [VERSION], requested: asked.dup.force_encoding(Encoding::UTF_8).scrub } }]
      end
      [400, { "content-type" => "application/json" }, [JSON.generate(jsonrpc: "2.0", id: nil, error: { code:, message:, **data })]]
    end

    def plain(status, error, description, **headers)
      [status, { "content-type" => "application/json", **headers.transform_keys(&:to_s) }, [JSON.generate(error:, error_description: description)]]
    end
  end
end
