# frozen_string_literal: true

require "test_helper"

# An agent may run a quote. It may bind nowhere: not in v1, not in v2, not in the web app.
class AgentAtEveryDoorTest < ActionDispatch::IntegrationTest
  include Doors

  setup do
    @agency = make_agency
    @quote = make_quotes(@agency, make_application(@agency)).fetch("larkmoor")
    @confirmation = confirm(@agency, @quote)
  end

  test "v2 refuses an agent, with its real token and with one that claims every scope" do
    [agent_token(@agency), forged_agent_token(@agency, :v2)].each do |token|
      v2(:post, "quotes/#{@quote.id}/bind", token, { confirmation: @confirmation })
      assert_response :forbidden
      assert_equal "agent_cannot_bind", response.parsed_body["code"]
    end
    assert_nothing_bound(refusals: 2)
  end

  test "v1 refuses an agent" do
    assert_equal "E401", v1(:post, "bind", agent_token(@agency), QuoteID: @quote.id, ConfirmationCode: @confirmation)["error_code"]
    assert_equal "E403", v1(:post, "bind", forged_agent_token(@agency, :v1), QuoteID: @quote.id, ConfirmationCode: @confirmation)["error_code"]
    assert_nothing_bound(refusals: 1)
  end

  test "the web app does not know tokens" do
    post "/quotes/#{@quote.id}/bind", params: { confirmation: @confirmation, authenticity_token: csrf("/sign_in") },
                                      headers: { "Authorization" => "Bearer #{forged_agent_token(@agency, :v2)}" }
    assert_redirected_to "/sign_in"
    get "/quotes/#{@quote.id}/confirmation.json", headers: { "Authorization" => "Bearer #{person_token(@agency, :v2)}" }
    assert_response :unauthorized
    assert_nothing_bound(refusals: 0)
  end

  test "what a person hands to an agent opens nothing here by itself" do
    v2(:get, "applications/#{@quote.application_id}", handed_token(@agency))
    assert_response :unauthorized
    assert_equal "E401", v1(:post, "bind", handed_token(@agency), QuoteID: @quote.id, ConfirmationCode: @confirmation)["error_code"]
    v2(:post, "quotes/#{@quote.id}/bind", handed_token(@agency), { confirmation: @confirmation })
    assert_response :unauthorized
    assert_nothing_bound(refusals: 0)
  end

  test "an agent approves no rules and moves no switch, whoever it acts for" do
    agent = both_roles(@agency).with(agent: @agency.client_id, scopes: Access::Actor::SCOPES)
    write_certificate
    id = write_change(2)
    assert_refused(:agent_has_no_role) { Quoting::Switch.forward!(agent, :larkmoor, from: "legacy") }
    assert_refused(:agent_cannot_approve) { Quoting::RuleChanges.approve!(agent, id, digest: Quoting::RuleChanges.find(agent, id).digest) }
  end

  test "one token is exchanged 120 times a minute, and another is not slowed down by it" do
    counts = Hash.new(0)
    store = TokenExchangesController.cache_store # in tests it forgets everything, so somebody has to count
    store.define_singleton_method(:increment) { |key, *, **| counts[key] += 1 }
    codes = Array.new(121) { exchange_nothing("one") }
    assert_equal [[400] * 120, 429], [codes.first(120), codes.last]
    assert_equal 400, exchange_nothing("another")
  ensure
    store.singleton_class.remove_method(:increment)
  end

  test "an agent sees nothing of another agency" do
    token = agent_token(make_agency)
    ["applications/#{@quote.application_id}", "applications/#{@quote.application_id}/appetite", "applications/#{@quote.application_id}/quotes", "quotes/#{@quote.id}"].each do |path|
      v2(:get, path, token)
      assert_response :not_found
    end
  end

  test "a person's own API token without a confirmation from the web app binds nothing" do
    v2(:post, "quotes/#{@quote.id}/bind", person_token(@agency, :v2), {})
    assert_equal [403, "confirmation_missing"], [response.status, response.parsed_body["code"]]
    assert_equal "E403", v1(:post, "bind", person_token(@agency, :v1), QuoteID: @quote.id)["error_code"]
    assert_nothing_bound(refusals: 2)
  end

  test "an agent runs a quote, and both names are in the audit" do
    token = agent_token(@agency)
    id = v2(:post, "applications", token, restaurant).fetch("id")
    v2(:post, "applications/#{id}/quotes", token, {})
    assert_response :accepted
    entry = audit(@agency, "quotes.requested").last
    assert_equal [@agency.actor.user_id, @agency.client_id], entry.values_at("sub", "act")
  end

  private

  def exchange_nothing(token)
    post "/oauth/token", params: { subject_token: token }
    response.status
  end

  def assert_nothing_bound(refusals:)
    assert_equal 0, within(@agency) { Policies::PolicyRow.count }
    assert_equal refusals, audit(@agency, "policy.bind.refused").size
  end
end
