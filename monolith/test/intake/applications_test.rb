# frozen_string_literal: true

require "test_helper"

class ApplicationsTest < ActiveSupport::TestCase
  setup { @agency = make_agency }

  test "answers are kept as given, and not answered stays not answered" do
    application = make_application(@agency, revenue: nil, employees: 0, sprinklered: false)
    assert_equal [nil, 0, false, nil], application.answers.values_at(:revenue, :employees, :sprinklered, :year_built)
    assert_equal application, Intake::Applications.find(@agency.actor, application.id)
  end

  test "a changed answer makes a new version, the same answer does not" do
    application = make_application(@agency)
    change = ->(**answers) { Intake::Applications.change(@agency.actor, application.id, answers).version }
    assert_equal [1, 2, 2, 3], [change.(revenue: 800_000), change.(revenue: 1), change.(business_name: "Bea's"), change.(revenue: nil)]
    assert_equal 3, audit(@agency, "application.changed").size
  end

  test "what is not an answer is refused by name" do
    { revenue: "800000", line: "BOP", state: "ZZ", class_code: "722511", effective_on: "31.12.2026", sprinklered: "yes", surprise: 1,
      business_name: " ", kind: nil, employees: 1.5 }.each do |field, value|
      error = assert_refused(:answer_invalid) { make_application(@agency, field => value) }
      assert_equal field, error.field
    end
  end

  test "an applicant that cannot exist is refused" do
    assert_equal :effective_on, assert_refused(:answer_invalid) { make_application(@agency, effective_on: Date.yesterday.iso8601) }.field
    assert_equal :owned_since, assert_refused(:answer_invalid) { make_application(@agency, founded_on: "2020-01-01", owned_since: "2019-01-01") }.field
    assert_equal :revenue, assert_refused(:answer_invalid) { make_application(@agency, revenue: 1_000_000_001) }.field
  end

  test "scopes are asked for" do
    reader = @agency.actor.with(scopes: ["applications:read"])
    assert_refused(:scope_missing) { Intake::Applications.create(reader, restaurant) }
    assert_refused(:scope_missing) { Intake::Applications.list(@agency.actor.with(scopes: [])) }
  end
end
