# frozen_string_literal: true

require "minitest/autorun"
require "rack/lint"
require "rack/mock_request"
require_relative "../lib/appetite/service"

class ServiceTest < Minitest::Test
  FACTS = {
    carrier: "velloway", line: "bop", state: "FL", class_code: "2022-541511", kind: "new_business",
    quoted_on: 2_461_390, effective_on: 2_461_407, revenue: 4_812_345, payroll: nil, employees: 37, power_units: nil,
    years_in_business: 14, years_owned: 14, owner_trade_years: 20, loss_count_3y: 0, loss_total_3y: 0,
    building_cover: false, building_age: nil, systems_age: nil, sprinklered: nil, coast_feet: 48_213,
    online_pct: 5, liquor_pct: 0, has_prior_wc: true
  }.freeze
  HISTORY = JSON.parse(File.read(File.join(Appetite::Service::RULEBOOKS, "history.json")))

  def setup
    @log = StringIO.new
    @http = Rack::MockRequest.new(Rack::Lint.new(Appetite::Service.load(log: @log)))
  end

  def id(version) = HISTORY.fetch(version - 1)["id"]
  def body(response) = JSON.parse(response.body)

  def post(rulebook: id(1), facts: FACTS, raw: nil, **headers)
    @http.post("/v1/decisions", input: raw || JSON.generate({ rulebook: rulebook, facts: facts }), **headers)
  end

  def refused(status, code, response)
    assert_equal [status, code], [response.status, body(response)["code"]]
    assert_equal "application/problem+json", response["content-type"]
    body(response)
  end

  def test_a_decision_names_the_rulebook_and_the_evaluator
    response = post
    source = %w[evaluator inputs].map { |name| File.binread(File.expand_path("../lib/appetite/#{name}.rb", __dir__)) }.join

    assert_equal 200, response.status
    assert_equal({ "rulebook" => id(1), "outcome" => "not_offered", "field" => nil, "reason" => "state_not_open_yet",
                   "evaluator_source" => Digest::SHA256.hexdigest(source) }, body(response))
  end

  def test_each_rulebook_answers_for_itself
    assert_equal "not_offered", body(post(rulebook: id(12)))["outcome"]
    assert_equal "accept", body(post(rulebook: id(13)))["outcome"]
    assert_equal %w[needs_answer revenue], body(post(rulebook: id(13), facts: { **FACTS, revenue: nil })).values_at("outcome", "field")
  end

  def test_an_unknown_rulebook_is_a_conflict_and_never_a_guess
    refused(409, "unknown_rulebook", post(rulebook: "0" * 64))
    refused(409, "unknown_rulebook", post(rulebook: "1"))
    refused(409, "unknown_rulebook", post(rulebook: id(1).upcase))
    refused(409, "unknown_rulebook", post(rulebook: "0" * 64, facts: {}))
  end

  def test_facts_outside_the_contract_are_refused_by_name
    { revenue: -1, employees: 1.5, state: "NV", class_code: "2022-454110", sprinklered: "yes", quoted_on: "2026-12-15",
      online_pct: 101, carrier: "another", kind: nil }.each do |field, value|
      problem = refused(422, "invalid_facts", post(facts: { **FACTS, field => value }))
      assert_equal [field.to_s], problem["fields"].keys
    end
  end

  def test_a_field_that_was_not_sent_is_not_a_missing_answer
    assert_equal ["revenue"], refused(422, "invalid_facts", post(facts: FACTS.except(:revenue)))["fields"].keys
    assert_equal ["facts"], refused(422, "invalid_facts", post(facts: { **FACTS, colour: 1 }))["fields"].keys
    refused(422, "invalid_facts", post(facts: nil))
    refused(422, "invalid_facts", post(facts: []))
  end

  def test_facts_that_contradict_each_other_are_refused
    assert_equal ["quoted_on"], refused(422, "invalid_facts", post(facts: { **FACTS, quoted_on: 2_461_408 }))["fields"].keys
    assert_equal ["years_owned"], refused(422, "invalid_facts", post(facts: { **FACTS, years_owned: 15 }))["fields"].keys
    assert_equal ["systems_age"],
                 refused(422, "invalid_facts", post(facts: { **FACTS, building_age: 3, systems_age: 4 }))["fields"].keys
  end

  def test_requests_that_are_not_requests
    refused(400, "bad_json", post(raw: "{"))
    refused(400, "bad_json", post(raw: ""))
    refused(400, "bad_json", post(raw: "\xff".b))
    refused(400, "bad_request", post(raw: "[]"))
    refused(400, "bad_request", post(raw: "{}"))
    refused(413, "too_large", post(raw: " " * 16_385))
    refused(404, "not_found", @http.get("/v1/rules"))
    response = @http.get("/v1/decisions")
    refused(405, "method_not_allowed", response)
    assert_equal "POST", response["allow"]
  end

  def test_health
    assert_equal({ "status" => "ok" }, body(@http.get("/healthz")))
    assert_equal ["ok", 13], body(@http.get("/readyz")).values_at("status", "rulebooks")
    assert_empty @log.string
  end

  def test_the_log_says_what_happened_and_nothing_about_the_applicant
    post("HTTP_X_REQUEST_ID" => "req-1")
    post(facts: { **FACTS, revenue: -4_812_345 })
    post(raw: '{"rulebook": "4812345')
    lines = @log.string.lines.map { |line| JSON.parse(line) }

    assert_equal ["req-1", 200, id(1), "velloway", "not_offered"], lines[0].values_at("request_id", "status", "rulebook", "carrier", "outcome")
    assert_equal [[422, "invalid_facts"], [400, "bad_json"]], lines[1, 2].map { |line| line.values_at("status", "problem") }
    assert_empty lines.flat_map(&:keys).uniq - %w[time request_id rulebook carrier outcome status ms problem]
    %w[4812345 48213 541511 FL].each { |value| refute_includes @log.string, value }
  end

  def test_a_request_id_is_only_taken_over_when_it_is_harmless
    assert_equal "abc.1", post("HTTP_X_REQUEST_ID" => "abc.1")["x-request-id"]
    refute_equal 'a"b', post("HTTP_X_REQUEST_ID" => 'a"b')["x-request-id"]
    assert_match(/\A\h{8}-/, post["x-request-id"])
  end

  def test_a_failure_inside_is_a_500_without_details
    service = Appetite::Service.load(log: @log)
    broken = Object.new
    def broken.read(*) = raise("secret 4812345")
    status, _, parts = service.call("REQUEST_METHOD" => "POST", "PATH_INFO" => "/v1/decisions", "rack.input" => broken)

    assert_equal 500, status
    refute_includes parts.join + @log.string, "4812345"
    assert_includes @log.string, '"error":"RuntimeError"'
  end

  def test_a_service_without_rulebooks_does_not_start
    assert_raises(ArgumentError) { Appetite::Service.load(__dir__) }
  end
end
