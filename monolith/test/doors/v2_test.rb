# frozen_string_literal: true

require "test_helper"
require "json_schemer"

# Real answers against openapi/v2.yaml. At the end every answer the file promises has to have been seen.
class V2Test < ActionDispatch::IntegrationTest
  include Doors

  FILE = YAML.load_file(Rails.root.join("openapi/v2.yaml"))
  SCHEMA = JSONSchemer.openapi(FILE)

  setup do
    @agency = make_agency
    @token = person_token(@agency, :v2)
    @seen = Set.new
  end

  test "every promised answer is given, and looks as promised" do
    application = call(:post, "/applications", 201, body: restaurant)
    id = application.fetch("id")
    call(:get, "/applications/{id}", 200, id:)
    call(:patch, "/applications/{id}", 200, id:, body: { revenue: 700_000 })
    assert_equal "accept", call(:get, "/applications/{id}/appetite", 200, id:).fetch("carriers").find { |row| row["carrier"] == "larkmoor" }["outcome"]
    assert_empty within(@agency) { Quoting::QuoteRequest.all.to_a }, "reading the appetite asks nobody for a price"
    call(:post, "/applications/{id}/quotes", 202, id:, body: { cover_limit: 1_000_000 })
    run_outbox(@agency)
    quote = call(:get, "/applications/{id}/quotes", 200, id:).fetch("quotes").find { |row| row["carrier"] == "larkmoor" }
    call(:get, "/quotes/{id}", 200, id: quote["id"])
    confirmation = confirm(@agency, Quoting::Quotes.find(@agency.actor, quote["id"]))

    refusals(id, quote["id"], confirmation)
    held_up(call(:post, "/applications", 201, body: restaurant).fetch("id"))

    policy = call(:post, "/quotes/{id}/bind", 201, id: quote["id"], body: { confirmation: })
    call(:get, "/policies/{id}", 200, id: policy["id"])
    run_outbox(@agency)
    assert_equal "issued", call(:get, "/policies/{id}", 200, id: policy["id"]).fetch("status")
    call(:patch, "/applications/{id}", 409, id:, body: { revenue: 1 })
    call(:post, "/applications/{id}/quotes", 409, id:, body: {})
    call(:post, "/quotes/{id}/bind", 409, id: quotes_of(@agency, Intake::Applications.find(@agency.actor, id)).fetch("fennimoor").id, body: { confirmation: })

    promised = FILE["paths"].flat_map { |path, methods| methods.except("parameters").flat_map { |method, operation| operation["responses"].keys.map { |status| [method, path, status] } } }
    assert_empty promised.to_set - @seen, "promised in the file and never seen"
  end

  test "the same key gets the same answer, once" do
    key = SecureRandom.uuid
    bodies = 2.times.map { v2(:post, "applications", @token, restaurant, key:) && response.body }
    assert_equal 1, bodies.uniq.size
    assert_equal "true", response.headers["Idempotent-Replayed"]
    assert_equal 1, audit(@agency, "application.created").size
    v2(:post, "applications", @token, restaurant(revenue: 1), key:)
    assert_equal [422, "idempotency_key_reused"], [response.status, response.parsed_body["code"]]
  end

  test "a bind that is sent again after a lost answer gives the same policy" do
    quote = make_quotes(@agency, make_application(@agency)).fetch("larkmoor")
    body = { confirmation: confirm(@agency, quote) }
    key = SecureRandom.uuid
    first = v2(:post, "quotes/#{quote.id}/bind", @token, body, key:)
    assert_equal first, v2(:post, "quotes/#{quote.id}/bind", @token, body, key:)
    assert_equal first["id"], v2(:post, "quotes/#{quote.id}/bind", @token, body).fetch("id")
    assert_equal 1, audit(@agency, "policy.bound").size
  end

  test "a refused bind is in the audit although its transaction was undone" do
    quote = make_quotes(@agency, make_application(@agency)).fetch("larkmoor")
    v2(:post, "quotes/#{quote.id}/bind", @token, { confirmation: "x" })
    assert_response :forbidden
    assert_equal ["confirmation_missing"], audit(@agency, "policy.bind.refused").map { |entry| entry.dig("data", "code") }
  end

  private

  def refusals(id, quote_id, confirmation)
    agent = agent_token(@agency, scope: "policies:read")
    paths = { "/applications" => [:post], "/applications/{id}" => %i[get patch], "/applications/{id}/appetite" => [:get], "/applications/{id}/quotes" => %i[get post], "/quotes/{id}" => [:get],
              "/quotes/{id}/bind" => [:post], "/policies/{id}" => [:get] }
    paths.each do |path, methods|
      methods.each do |method|
        call(method, path, 401, id:, body: {}, token: "nonsense")
        call(method, path, 403, id:, body: {}, token: path.start_with?("/policies") ? agent_token(@agency, scope: "quotes:read") : agent)
        call(method, path, 404, id: 0, body: {}) if path.include?("{id}")
        call(method, path, 400, id:, body: {}, key: nil) if method == :post
      end
    end
    call(:post, "/applications", 422, body: restaurant(revenue: "a lot"))
    call(:patch, "/applications/{id}", 422, id:, body: { revenue: -1 })
    call(:post, "/applications/{id}/quotes", 422, id:, body: { cover_limit: 3 })
    late = make_application(@agency).id
    within(@agency) { Intake::Submission.where(id: late).update_all(effective_on: 2.days.ago) }
    call(:get, "/applications/{id}/appetite", 409, id: late)
    key = SecureRandom.uuid
    call(:post, "/applications", 201, body: restaurant, key:)
    call(:post, "/quotes/{id}/bind", 422, id: quote_id, body: { confirmation: }, key:)
  end

  def held_up(id)
    while_the_switch_is_held(@agency, "larkmoor") do
      call(:get, "/applications/{id}/appetite", 503, id:)
      call(:post, "/applications/{id}/quotes", 503, id:, body: {})
    end
    assert_equal "1", response.headers["Retry-After"]
    call(:get, "/applications/{id}/appetite", 200, id:)
  end

  def call(method, path, status, body: nil, id: nil, token: @token, key: SecureRandom.uuid)
    public_send(method, "/api/v2#{path.sub("{id}", id.to_s)}", params: method == :get ? nil : body, as: method == :get ? nil : :json,
                headers: { "Authorization" => "Bearer #{token}", "Idempotency-Key" => key }.compact)
    assert_equal status, response.status, "#{method} #{path}: #{response.body}"
    type = status < 400 ? "application/json" : "application/problem+json"
    assert_equal type, response.media_type
    pointer = ["paths", path.gsub("/", "~1"), method, "responses", status, "content", type.gsub("/", "~1"), "schema"].join("/")
    errors = SCHEMA.ref("#/#{pointer.gsub("{", "%7B").gsub("}", "%7D").gsub("+", "%2B")}").validate(JSON.parse(response.body)).map { |error| error["error"] }
    assert_empty errors, "#{method} #{path} #{status}: #{response.body}"
    @seen << [method.to_s, path, status.to_s]
    response.parsed_body
  end
end
