# frozen_string_literal: true

require "test_helper"

class WebTest < ActionDispatch::IntegrationTest
  include Doors

  setup { @agency = make_agency }

  test "a person signs in, asks the carriers, reads the quote and binds it" do
    sign_in(@agency)
    application = make_application(@agency)
    page = "/applications/#{application.id}"
    post "#{page}/quotes", params: { authenticity_token: form_token(page, "form[action='#{page}/quotes']") }
    assert_response :ok
    run_outbox(@agency)
    quote = quotes_of(@agency, application).fetch("larkmoor")

    get "/quotes/#{quote.id}/confirmation"
    assert_select "dd", text: "Bea's Bistro"
    assert_select "dd", text: "$#{ActiveSupport::NumberHelper.number_to_delimited(quote.premium)}"
    fields = css_select("form[action='/quotes/#{quote.id}/bind'] input[type=hidden]").to_h { |input| [input["name"], input["value"]] }
    post "/quotes/#{quote.id}/bind", params: fields
    assert_redirected_to page
    follow_redirect!
    assert_select "strong", "Bound"
  end

  test "a switch that is held for too long is a page that says so" do
    sign_in(@agency)
    page = "/applications/#{make_application(@agency).id}"
    token = form_token(page, "form[action='#{page}/quotes']")
    while_the_switch_is_held(@agency, "larkmoor") { post "#{page}/quotes", params: { authenticity_token: token } }
    assert_response :service_unavailable
    assert_equal "1", response.headers["Retry-After"]
    assert_select ".refused p", /Try again/
  end

  test "a bind without the form's own token is refused" do
    sign_in(@agency)
    quote = make_quotes(@agency, make_application(@agency)).fetch("larkmoor")
    get "/quotes/#{quote.id}/confirmation.json"
    post "/quotes/#{quote.id}/bind", params: { confirmation: response.parsed_body["confirmation"] }
    assert_response :unprocessable_content
    assert_equal 0, within(@agency) { Policies::PolicyRow.count }
  end

  test "a wrong password, an unknown address and an unknown agency look the same" do
    pages = [[@agency.slug, @agency.email, "wrong"], [@agency.slug, "no@one.example", "wrong"], ["none", @agency.email, "wrong"]].map do |agency, email, password|
      post "/sign_in", params: { agency:, email:, password:, authenticity_token: csrf("/sign_in") }
      assert_response :unprocessable_content
      css_select("main").text
    end
    assert_equal 1, pages.uniq.size
  end

  test "who signed out is out, with every token that came from the session" do
    sign_in(@agency)
    token = post("/session/token", params: { audience: "v2" }, headers: { "X-CSRF-Token" => csrf("/") }) && response.parsed_body.fetch("access_token")
    post "/session/token.json", params: { audience: "agents", agent: @agency.client_id, scope: "quotes:read" }, headers: { "X-CSRF-Token" => csrf("/") }
    assert_equal "quotes:read", Access::Tokens.claims(response.parsed_body.fetch("access_token"), audience: :agents)["scope"]
    post "/session/token.json", params: { audience: "agents", agent: @agency.client_id, scope: "policies:bind" }, headers: { "X-CSRF-Token" => csrf("/") }
    assert_response :unprocessable_content
    v2(:get, "applications/0", token)
    assert_response :not_found
    delete "/sign_out", headers: { "X-CSRF-Token" => csrf("/") }
    v2(:get, "applications/0", token)
    assert_response :unauthorized
    get "/"
    assert_redirected_to "/sign_in"
  end

  private

  def form_token(page, form)
    get page
    css_select("#{form} input[name=authenticity_token]").first["value"]
  end
end
