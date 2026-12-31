# frozen_string_literal: true

require "test_helper"
require Rails.root.join("../appetite/lib/appetite/service").to_s

# The real legacy code, the real service with the real rulebooks, over HTTP. No rule is replaced here.
class RealServiceTest < ActiveSupport::TestCase
  BOOKS = Rails.root.join("../appetite/rulebooks")
  LINES = %w[bop gl wc auto].freeze

  setup do
    @agency = make_agency(licences: [])
    Quoting::Engines.legacy = nil
    Rails.configuration.x.proof[:rulebook] = "v01.json"
    Rails.configuration.x.proof[:rulebooks] = "v*.json"
    %w[v01 v02].each { |name| write_proof("#{name}.json", File.binread(BOOKS.join("#{name}.json"))) }
    @v01, @v02 = %w[v01.json v02.json].map { |name| sha(name) }
    app = Appetite::Service.load(BOOKS.to_s, log: StringIO.new)
    @server = Puma::Server.new(app, nil, { min_threads: 1, max_threads: 4, log_writer: Puma::LogWriter.null })
    Quoting::Engines.service = Quoting::AppetiteClient.new("http://127.0.0.1:#{@server.add_tcp_listener("127.0.0.1", 0).addr[1]}")
    @server.run
    write_certificate(rulebook: @v01, evaluator_source: Appetite::EVALUATOR_SOURCE)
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

  test "the first mistake is mended by v02, once the list is approved" do
    switch_to_service
    shop = make_application(@agency, class_code: "2017-453998")
    assert_equal [:accept, nil], decide(shop)

    FileUtils.mkdir_p(File.join(proof_root, "changes"))
    write_certificate(file: "changes/#{@v02}.json", equal: false, before: @v01, rulebook: @v02, evaluator_source: Appetite::EVALUATOR_SOURCE,
                      regions: ["class_code: 2017-453998 => accept becomes needs_answer class_code"])
    Quoting::RuleChanges.approve!(@agency.actor, @v02, digest: Quoting::RuleChanges.find(@agency.actor, @v02).digest)
    Quoting::Switch.change_rulebook!(operator(@agency), :larkmoor, from: @v01, to: @v02)

    assert_equal [:accept, nil], decide(shop), "a decision that was given stays"
    assert_equal [:needs_answer, :class_code], decide(make_application(@agency, class_code: "2017-453998"))
  end

  test "the prover's own bound opens the step at 4,741 clean requests and not one earlier" do
    Quoting::Engines.bound = nil
    root = Rails.configuration.x.proof[:root]
    Rails.configuration.x.proof[:root] = Rails.root.join("..").to_s
    bound = Quoting::Engines.bound
    Rails.configuration.x.proof[:root] = root
    upper = ->(requests, mismatches = 0) { bound.call(requests:, mismatches:, alpha: Quoting::Switch::ALPHA) }
    assert_equal [true, false, false, false], [upper.(4_741), upper.(4_740), upper.(4_741, 1), upper.(0)].map { |rate| rate <= Quoting::Switch::LIMIT }
  end

  private

  def decide(application) = Quoting::Decisions.ensure(@agency.id, application.id, carriers: ["larkmoor"]).fetch("larkmoor").answer.then { |answer| [answer.outcome, answer.field] }

  def switch_to_service
    # The evidence of this test alone: the real rulebook has the same id for every test, so the bound is replaced.
    Quoting::Engines.bound = ->(**) { 0.0 }
    %w[legacy shadow canary].each { |from| Quoting::Switch.forward!(operator(@agency), :larkmoor, from:) }
  end
end
