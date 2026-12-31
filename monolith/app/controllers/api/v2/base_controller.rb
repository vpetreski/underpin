# frozen_string_literal: true

module Api
  module V2
    # Bearer tokens, problem+json (RFC 9457), and an Idempotency-Key on every POST. Described in openapi/v2.yaml.
    class BaseController < ActionController::API
      STATUS = { unauthenticated: 401, forbidden: 403, not_found: 404, conflict: 409, invalid: 422, unavailable: 503 }.freeze
      KEY = /\A[\x21-\x7e]{8,100}\z/

      before_action :authenticate
      rescue_from(Access::Refused) { |refused| problem(STATUS.fetch(refused.kind), refused.code, refused.message, field: refused.field) }
      include WaitsNoLonger
      rescue_from(ActionDispatch::Http::Parameters::ParseError) { problem(400, :body_unreadable, "The body is not JSON.") }

      private

      attr_reader :actor

      def authenticate
        token = request.authorization.to_s[/\ABearer (\S+)\z/, 1]
        raise Access::Refused.new(:unauthenticated, :token_missing, "Send a bearer token.") unless token

        @actor = Access::Tokens.verify(token, audience: :v2)
        return if Access::Sessions.live?(@actor)

        raise Access::Refused.new(:unauthenticated, :session_ended, "The session behind this token has ended.")
      end

      def body
        given = request.request_parameters.except(controller_name.singularize)
        given.is_a?(Hash) ? given.to_h : {}
      end

      # Same key, same answer. The block returns [status, body].
      def once(&)
        key = request.headers["Idempotency-Key"].to_s
        return problem(400, :idempotency_key_missing, "Send an Idempotency-Key of 8 to 100 characters.") unless key.match?(KEY)

        fingerprint = Digest::SHA256.hexdigest([request.request_method, request.path, request.raw_post].join("\n"))
        result = Access::Idempotency.run(actor, key:, fingerprint:, &)
        response.headers["Idempotent-Replayed"] = "true" if result.replayed
        render json: result.body, status: result.status
      end

      def problem(status, code, detail, field: nil)
        response.headers["WWW-Authenticate"] = "Bearer" if status == 401
        body = { type: "urn:underpin:problem:#{code}", title: code.to_s.humanize, status:, detail:, code: }
        body[:field] = field if field
        render body: JSON.generate(body), content_type: "application/problem+json", status:
      end
    end
  end
end
