# frozen_string_literal: true

require_relative "database_check"
require_relative "lever"
require "#{REPOSITORY}/prover/lib/underpin/bound"

# The twelve routes, two agencies and six carriers, and what the traffic says about them.
class Routes
  LIMIT = 0.001
  Evidence = Data.define(:requests, :mismatches) do
    def bound = Underpin::Bound.upper(mismatches:, requests:, alpha: 0.05)
    def holds? = bound <= LIMIT
    def to_s = "#{requests} compared, #{mismatches} differ or failed, at most #{format("%.3f", bound * 100)} % wrong"
  end

  attr_reader :lever

  def initialize(database)
    @database = database
    @lever = Lever.new
  end

  def all = @database.rows("select t.slug agency, s.carrier, s.state, s.rulebook, s.version, extract(epoch from s.updated_at)::float8 moved from switches s join tenants t on t.id = s.tenant_id")
                     .to_h { |row| [[row["agency"], row["carrier"]], row] }

  def state(agency, carrier) = all.dig([agency, carrier], "state") || "legacy"

  # The first rulebook only: a later one is meant to differ and is not compared.
  def evidence
    found = @database.rows("select carrier, requests, mismatches from shadow_tallies where rulebook = $1", [Rules::FIRST]).to_h { |row| [row["carrier"], row] }
    Lever::CARRIERS.to_h { |carrier| [carrier, Evidence.new(requests: found.dig(carrier, "requests") || 0, mismatches: found.dig(carrier, "mismatches") || 0)] }
  end

  # Moves every route of the list. => { [agency, carrier] => answer }
  def move(command, from, routes: every)
    routes.to_h { |agency, carrier| [[agency, carrier], @lever.public_send(command, agency, carrier, from)] }
  end

  def every(carriers = Lever::CARRIERS, agencies = Lever::AGENCIES) = agencies.product(carriers)

  def table
    now = all
    evidence.map do |carrier, seen|
      states = Lever::AGENCIES.map { |agency| "#{agency} #{now.dig([agency, carrier], "state") || "legacy"}".ljust(16) }
      "  #{carrier.ljust(11)} #{states.join("  ")}  #{seen}"
    end
  end
end
