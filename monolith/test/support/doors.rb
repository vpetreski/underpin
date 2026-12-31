# frozen_string_literal: true

require "action_dispatch/testing/request_encoder"

# Rails' test client reads JSON, but does not know that this is JSON too.
Mime::Type.register "application/problem+json", :problem
ActionDispatch::RequestEncoder.register_encoder :problem, response_parser: ->(body) { JSON.parse(body) }

# Requests through each of the three doors.
module Doors
  def person_token(agency, audience, agent: nil) = Access::Tokens.for_person(agency.actor, audience:, agent:)

  # What a person hands to the agent: good at the agents' server and at no door here.
  def handed_token(agency, agent: agency.client_id) = person_token(agency, :agents, agent:)

  # The way an agent really gets its token: over HTTP, with its own secret.
  def agent_token(agency, scope: Access::Actor::AGENT_SCOPES.join(" "))
    post "/oauth/token", params: { grant_type: Access::TokenExchange::GRANT, subject_token: handed_token(agency),
                                   subject_token_type: Access::TokenExchange::ACCESS_TOKEN, audience: "underpin:v2", scope: },
                         headers: { "Authorization" => ActionController::HttpAuthentication::Basic.encode_credentials(agency.client_id, agency.client_secret) }
    assert_response :ok
    response.parsed_body.fetch("access_token")
  end

  # What our own key could sign if the exchange had a mistake. The bind has to refuse it all the same.
  def forged_agent_token(agency, audience)
    Access::Tokens.issue(agency.actor, audience, 60, scope: Access::Actor::SCOPES.join(" "), act: { sub: agency.client_id })
  end

  def v1(method, path, token, **params)
    public_send(method, "/api/v1/#{path}", params:, headers: { "X-Auth-Token" => token }, as: method == :get ? nil : :json)
    response.parsed_body
  end

  def v2(method, path, token, body = nil, key: SecureRandom.uuid)
    headers = { "Authorization" => "Bearer #{token}", "Idempotency-Key" => key }.compact
    public_send(method, "/api/v2/#{path}", params: body, headers:, as: method == :get ? nil : :json)
    response.parsed_body
  end

  def sign_in(agency, email: agency.email)
    post "/sign_in", params: { agency: agency.slug, email:, password: Agency::PASSWORD, authenticity_token: csrf("/sign_in") }
    assert_redirected_to "/"
  end

  def csrf(path)
    get path
    css_select("meta[name=csrf-token]").first["content"]
  end
end
