# frozen_string_literal: true

require "test_helper"

class TokenExchangeTest < ActiveSupport::TestCase
  setup do
    @agency = make_agency
    @subject = handed
  end

  test "the agent gets a weaker token that names the person and itself" do
    given = exchange
    actor = Access::Tokens.verify(given[:access_token], audience: :v2)
    assert_equal [@agency.actor.user_id, @agency.client_id, %w[quotes:run]], [actor.user_id, actor.agent, actor.scopes]
    assert_equal 300, given[:expires_in]
    assert_equal [@agency.client_id], audit(@agency, "token.exchanged").map { |entry| entry["act"] }
  end

  test "it cannot be had with the right to bind" do
    assert_error("invalid_scope") { exchange({ "scope" => "quotes:run policies:bind" }) }
    within(@agency) { Access::Agent.update_all(scopes: Access::Actor::SCOPES) }
    assert_error("invalid_scope") { exchange({ "scope" => "policies:bind" }) }
    # Nobody gets such a token from us. If one existed, it would still not help.
    strong = Access::Tokens.issue(@agency.actor, :agents, 60, scope: "policies:bind", may_act: { sub: @agency.client_id })
    assert_error("invalid_scope") { exchange({ "subject_token" => strong, "scope" => "policies:bind" }) }
  end

  test "only for one audience, with a scope, without an actor of its own" do
    assert_error("invalid_target") { exchange({ "audience" => "underpin:v1" }) }
    assert_error("invalid_scope") { exchange({ "scope" => "" }) }
    assert_error("invalid_request") { exchange({ "actor_token" => "x" }) }
    assert_error("invalid_request") { exchange({ "subject_token_type" => "urn:ietf:params:oauth:token-type:saml2" }) }
    assert_error("unsupported_grant_type") { exchange({ "grant_type" => "password" }) }
  end

  test "only for the agent the person named, with its secret" do
    assert_error("invalid_client") { exchange(secret: "wrong") }
    assert_error("invalid_grant") { exchange({ "subject_token" => handed(agent: "agent-else") }) }
    unnamed = Access::Tokens.issue(@agency.actor, :agents, 60, scope: "quotes:run")
    assert_error("invalid_grant") { exchange({ "subject_token" => unnamed }) }
    within(@agency) { Access::Agent.update_all(active: false) }
    assert_error("invalid_client") { exchange }
  end

  test "a token of the person's own is not for an agent, and one for an agent opens no API" do
    assert_error("invalid_grant") { exchange({ "subject_token" => Access::Tokens.for_person(@agency.actor, audience: :v2) }) }
    %i[v1 v2].each { |audience| assert_refused(:token_invalid) { Access::Tokens.verify(@subject, audience:) } }
    assert_refused(:audience_invalid) { Access::Tokens.for_person(@agency.actor, audience: :v2, agent: @agency.client_id) }
    assert_refused(:audience_invalid) { Access::Tokens.for_person(@agency.actor, audience: :agents) }
  end

  test "the agent gets no more than the person gave, and the person cannot give the bind" do
    reading = handed(scopes: %w[quotes:read])
    assert_equal "quotes:read", exchange({ "subject_token" => reading, "scope" => "quotes:read" })[:scope]
    assert_error("invalid_scope") { exchange({ "subject_token" => reading, "scope" => "quotes:read quotes:run" }) }
    assert_refused(:scope_invalid) { handed(scopes: %w[quotes:read policies:bind]) }
    refute_includes Access::Tokens.claims(@subject, audience: :agents)["scope"], "bind"
  end

  test "an agent's token is not exchanged again, and nothing is after the session ended" do
    assert_error("invalid_grant") { exchange({ "subject_token" => exchange[:access_token] }) }
    # What our own key could sign by mistake: for the right server, naming the right agent, and still an agent's.
    again = Access::Tokens.issue(@agency.actor, :agents, 60, scope: "quotes:run", act: { sub: @agency.client_id }, may_act: { sub: @agency.client_id })
    assert_error("invalid_grant") { exchange({ "subject_token" => again }) }
    Access::Sessions.sign_out(@agency.actor)
    assert_error("invalid_grant") { exchange }
  end

  test "a token is refused at another door, when it is old, when it is changed, and when it is not signed" do
    refused = ->(token, audience = :agents) { assert_refused(:token_invalid) { Access::Tokens.verify(token, audience:) } }
    refused.(@subject, :v1)
    refused.(@subject, :v2)
    assert Access::Tokens.verify(@subject, audience: :agents)
    refused.(@subject.sub(/\.[^.]{4}/, ".AAAA"))
    refused.(JWT.encode(JWT.decode(@subject, nil, false).first, nil, "none"))
    refused.(JWT.encode(JWT.decode(@subject, nil, false).first, OpenSSL::PKey::EC.generate("prime256v1"), "ES256"))
    travel(11.minutes) { refused.(@subject) }
  end

  test "an earlier actor inside act gives no right" do
    token = Access::Tokens.issue(@agency.actor, :v2, 60, scope: "quotes:read", act: { sub: "now", act: { sub: "before" } })
    assert_equal "now", Access::Tokens.verify(token, audience: :v2).agent
  end

  private

  def handed(agent: @agency.client_id, **) = Access::Tokens.for_person(@agency.actor, audience: :agents, agent:, **)

  def exchange(changes = {}, secret: @agency.client_secret)
    Access::TokenExchange.call(params(changes), client_id: @agency.client_id, client_secret: secret)
  end

  def params(changes)
    { "grant_type" => Access::TokenExchange::GRANT, "subject_token" => @subject, "subject_token_type" => Access::TokenExchange::ACCESS_TOKEN,
      "audience" => "underpin:v2", "scope" => "quotes:run" }.merge(changes)
  end

  def assert_error(code, &) = assert_equal(code, assert_raises(Access::TokenExchange::Error, &).code)
end
