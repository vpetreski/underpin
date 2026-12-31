# frozen_string_literal: true

require "test_helper"

# v1 is frozen: clients depend on every byte of it. The answers are compared with the files in test/fixtures/v1, where only
# numbers and dates that cannot be the same twice are replaced. A difference is a broken client, not a file to update.
class V1FrozenTest < ActionDispatch::IntegrationTest
  include Doors

  SUBMISSION = { BusinessName: "Bea's Bistro", LOB: "BOP", State: "NY", NAICS: "722511", EffDate: nil, Renewal: "N", AnnualRevenue: "$800,000.00", Payroll: "200,000",
                 NumEmployees: "9", DateEstablished: "04/01/2015", OwnedSince: "04/01/2015", YearsExperience: "", NumLosses: "0", LossAmount: "$0.00",
                 BldgCoverage: "N", PriorWC: "Y" }.freeze

  # What each carrier says here, so that every word v1 has is in the frozen files.
  SAYS = {
    larkmoor: [:accept, nil, :within_appetite], velloway: [:accept, nil, :within_appetite], dunmarrow: [:refer, nil, :surplus_lines],
    fennimoor: [:needs_answer, :coast_feet, :answer_missing], quillhaven: [:decline, nil, :class_outside_appetite], tarnsey: [:not_offered, nil, :line_not_written]
  }.freeze

  # Numbers that are different in every run. The pattern freezes how they look.
  CHANGING = { /(?<="SubmissionID":|"PolicyID":|"QuoteID":)\d+/ => "0", /(?<=")B-[A-Z0-9]{10}(?=")/ => "B-0000000000", /(?<=")LAR-\d{8}(?=")/ => "LAR-00000000" }.freeze

  setup do
    @agency = make_agency
    @token = person_token(@agency, :v1)
    @starts = 40.days.from_now.to_date.strftime("%m/%d/%Y")
    @dates = { @starts => "STARTS", 30.days.from_now.strftime("%m/%d/%Y") => "ENDS" }
    Quoting::Engines.legacy = ->(facts) { %i[outcome field reason].zip(SAYS.fetch(facts.carrier)).to_h }
  end

  # Not in the frozen files: until now a row that was held for too long gave a page of HTML with the status 500.
  test "a switch that is held for too long is an error with a number, as every other" do
    id = v1(:post, "submissions", @token, submission: SUBMISSION.merge(EffDate: @starts)).fetch("SubmissionID")
    said = while_the_switch_is_held(@agency, "larkmoor") { v1(:post, "submissions/#{id}/get_quotes", @token) }
    assert_equal [200, false, "E503", "1"], [response.status, *said.values_at("success", "error_code"), response.headers["Retry-After"]]
  end

  test "the whole life of a submission, byte for byte" do
    id = v1(:post, "submissions", @token, submission: SUBMISSION.merge(EffDate: @starts)).fetch("SubmissionID")
    frozen "create"
    v1(:get, "submissions/#{id}", @token)
    frozen "show"
    v1(:post, "submissions/#{id}/get_quotes", @token)
    frozen "get_quotes"
    run_outbox(@agency)
    v1(:get, "submissions/#{id}/quotes", @token)
    frozen "quotes"

    quote = quotes_of(@agency, Intake::Applications.find(@agency.actor, id)).fetch("larkmoor")
    policy = v1(:post, "bind", @token, QuoteID: quote.id, ConfirmationCode: confirm(@agency, quote)).fetch("PolicyID")
    frozen "bind"
    v1(:get, "policies/#{policy}", @token)
    frozen "policy_bound"
    run_outbox(@agency)
    v1(:get, "policies/#{policy}", @token)
    frozen "policy_issued"
  end

  test "errors are a 200 with a number" do
    v1(:get, "submissions/0", @token)
    frozen "error_not_found"
    v1(:get, "submissions/0", "nonsense")
    frozen "error_token"
    v1(:post, "submissions", @token, submission: { BusinessName: "X", LOB: "BOP", State: "NY", NAICS: "722511", EffDate: "2027-13-45" })
    frozen "error_date"
  end

  test "every answer says that v1 ends, and when" do
    v1(:get, "submissions/0", "nonsense")
    assert_equal ["@1798761600", "Fri, 31 Dec 2027 23:59:59 GMT", '</api/v2>; rel="successor-version"'], response.headers.values_at("Deprecation", "Sunset", "Link")
  end

  private

  def frozen(name)
    assert_response :ok
    assert_equal "application/json; charset=utf-8", response.headers["Content-Type"]
    body = CHANGING.merge(@dates).reduce(response.body.dup.force_encoding(Encoding::UTF_8)) { |text, (value, word)| text.gsub(value, word) }
    assert_equal File.read(File.join(__dir__, "../fixtures/v1/#{name}.json")).chomp, body, name
  end
end
