# frozen_string_literal: true

# RFC 8693. The agent authenticates as the client, with HTTP Basic.
class TokenExchangesController < ActionController::API
  include ActionController::HttpAuthentication::Basic::ControllerMethods

  before_action { response.headers["Cache-Control"] = "no-store" }

  def create
    client_id, client_secret = ActionController::HttpAuthentication::Basic.has_basic_credentials?(request) ? ActionController::HttpAuthentication::Basic.user_name_and_password(request) : nil
    render json: Access::TokenExchange.call(request.request_parameters.transform_values(&:to_s), client_id:, client_secret:)
  rescue Access::TokenExchange::Error => e
    response.headers["WWW-Authenticate"] = 'Basic realm="underpin"' if e.code == "invalid_client"
    render json: { error: e.code, error_description: e.message }, status: e.code == "invalid_client" ? :unauthorized : :bad_request
  end
end
