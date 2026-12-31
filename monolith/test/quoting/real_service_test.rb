# frozen_string_literal: true

require "test_helper"
require Rails.root.join("../appetite/lib/appetite/service").to_s

# The real legacy code, the real service with the real rulebooks over HTTP, the committed certificates and the prover's
# own bound. Nothing is replaced here.
class RealServiceTest < ActiveSupport::TestCase
  LINES = %w[bop gl wc auto].freeze

  setup do
    @agency = make_agency(licenses: [])
    Rails.configuration.x.proof = @proof_before
    Quoting::Engines.legacy = Quoting::Engines.bound = nil
    @v01, @v02 = %w[v01 v02].map { |name| Digest::SHA256.file(Rails.root.join("../appetite/rulebooks/#{name}.json")).hexdigest }
    app = Appetite::Service.load(Rails.root.join("../appetite/rulebooks").to_s, log: StringIO.new)
    @server = Puma::Server.new(app, nil, { min_threads: 1, max_threads: 4, log_writer: Puma::LogWriter.null })
    Quoting::Engines.service = Quoting::AppetiteClient.new("http://127.0.0.1:#{@server.add_tcp_listener("127.0.0.1", 0).addr[1]}")
    @server.run
  end

  teardown { @server.stop(true) }

  test "all six carriers in the shadow: every comparison is equal, for applicants with and without answers" do
    carriers = Appetite::Fields::CARRIERS
    carriers.each { |carrier| Quoting::Switch.forward!(operator(@agency), carrier, from: "legacy") }
    40.times do |number|
      random = Random.new(number)
      answers = { line: LINES[number % 4], state: Appetite::Fields::STATES.sample(random:).to_s, class_code: Appetite::Fields::CLASS_CODES.sample(random:),
                  revenue: [nil, 0, 5_000_000, 5_000_400, 12_000_000].sample(random:), payroll: [nil, 750_000, 750_001, 6_000_000].sample(random:),
                  building_cover: [nil, true, false].sample(random:), coast_feet: [nil, 1_320, 1_321].sample(random:), power_units: [nil, 25, 26].sample(random:),
                  has_prior_wc: [nil, true, false].sample(random:), year_built: [nil, 1970, 2015].sample(random:) }
      Quoting::Decisions.ensure(@agency.id, make_application(@agency, **answers).id)
    end
    nil while Quoting::CompareJob.new.send(:sweep, @agency.id) == Quoting::CompareJob::BATCH

    rows = within(@agency) { Quoting::Comparison.all.to_a }
    assert_equal 240, rows.size
    assert_empty rows.reject { |row| row.result == "equal" }.map { |row| [row.failure, row.legacy, row.service] }
    assert_operator rows.map { |row| row.legacy["outcome"] }.uniq.size, :>=, 4, "the applicants are too much alike"
  end

  test "from the legacy code to the service, and to v02 once a person approved the list" do
    shop = make_application(@agency, class_code: "2017-453998")
    forward("legacy")
    assert_refused(:bound_too_high) { forward("shadow") }
    add_clean_requests(4_741)
    forward("shadow")
    assert_equal ["service", @v01], forward("canary").then { |route| [route.state, route.rulebook] }
    assert_equal [:accept, nil, @v01], decide(shop)

    assert_refused(:changes_not_approved) { mend }
    change = Quoting::RuleChanges.find(@agency.actor, @v02)
    assert_includes change.summary.map { |kind| kind.values_at(:from, :to) }, ["accept", "needs_answer class_code"]
    Quoting::RuleChanges.approve!(approver(@agency), @v02, digest: change.digest)
    assert_equal @v02, mend.rulebook

    assert_equal [:accept, nil, @v01], decide(shop), "a decision that was given stays"
    assert_equal [:needs_answer, :class_code, @v02], decide(make_application(@agency, class_code: "2017-453998"))
  end

  test "the switch hashes the files that the proof hashed" do
    script = "require 'json'; require './proof/certify'; puts JSON.generate(Proof.hashes)"
    proof = Bundler.with_unbundled_env { IO.popen([RbConfig.ruby, "-e", script], chdir: Rails.root.join("..").to_s, &:read) }
    ours = %i[prover schema legacy_source].to_h { |name| [name.to_s, Quoting::Certificate.of_the_move.send(:hash_of, name)] }
    assert_equal JSON.parse(proof), ours.merge("evaluator_source" => Appetite::EVALUATOR_SOURCE)
    Dir[Rails.root.join("../reports/certificates/*.json")].each do |file|
      assert_empty Quoting::Certificate.of_change(File.basename(file, ".json")).problems(running: Appetite::EVALUATOR_SOURCE), file
    end
  end

  test "the prover's own bound opens the step at 4,741 clean requests and not one earlier" do
    upper = ->(requests, mismatches = 0) { Quoting::Engines.bound.call(requests:, mismatches:, alpha: Quoting::Switch::ALPHA) }
    assert_equal [true, false, false, false], [upper.(4_741), upper.(4_740), upper.(4_741, 1), upper.(0)].map { |rate| rate <= Quoting::Switch::LIMIT }
  end

  private

  def forward(from) = Quoting::Switch.forward!(operator(@agency), :larkmoor, from:)
  def mend = Quoting::Switch.change_rulebook!(operator(@agency), :larkmoor, from: @v01, to: @v02)

  def decide(application)
    decision = Quoting::Decisions.ensure(@agency.id, application.id, carriers: ["larkmoor"]).fetch("larkmoor")
    [decision.answer.outcome, decision.answer.field, decision.rulebook]
  end

  # The counter is shared by all tenants, and another test may be counting on it at this moment.
  def add_clean_requests(number)
    key = { carrier: "larkmoor", rulebook: @v01, evaluator_source: Appetite::EVALUATOR_SOURCE }
    within(@agency) do
      Quoting::ShadowTally.insert(key, unique_by: key.keys, record_timestamps: false)
      Quoting::ShadowTally.where(key).update_all(["requests = requests + :more, answered_in_a_row = answered_in_a_row + :more", { more: number }])
    end
  end
end
