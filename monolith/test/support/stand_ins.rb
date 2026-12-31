# frozen_string_literal: true

require "puma"
require "puma/server"

# What the monolith does not own, in small: rules, the service over real HTTP, the bound, and a proof on disk.
module StandIns
  # A real server on a real port. `mode` decides how it behaves, or a proc that gets the number of the call.
  class Service
    attr_accessor :mode, :rules, :rulebook, :evaluator_source
    attr_reader :calls, :url

    def initialize(rulebook)
      @rulebook = rulebook
      @evaluator_source = "e" * 64
      @rules = ->(_facts) { { outcome: :accept, field: nil, reason: :within_appetite } }
      @mode = :well
      @calls = 0
      @server = Puma::Server.new(method(:answer), nil, { min_threads: 1, max_threads: 4, log_writer: Puma::LogWriter.null })
      @url = "http://127.0.0.1:#{@server.add_tcp_listener("127.0.0.1", 0).addr[1]}"
      @server.run
    end

    def stop = @server.stop(true)

    def answer(env)
      @calls += 1
      mode = @mode.respond_to?(:call) ? @mode.call(@calls) : @mode
      asked = JSON.parse(env["rack.input"].read, symbolize_names: true)
      sleep 1.5 if mode == :hangs
      return [500, {}, ["no"]] if mode == :breaks
      return [200, {}, ["<html>"]] if mode == :babbles
      return [200, {}, Enumerator.new { |body| 30.times { (body << " ") && sleep(0.1) } }] if mode == :drips
      return [409, {}, ["{}"]] unless [*rulebook].include?(asked[:rulebook])

      [200, { "content-type" => "application/json" }, [JSON.generate({ rulebook: asked[:rulebook], evaluator_source:, **rules.call(asked[:facts]) })]]
    end
  end

  ACCEPT = ->(_facts) { { outcome: :accept, field: nil, reason: :within_appetite } }
  DECLINE = ->(_facts) { { outcome: :decline, field: nil, reason: :class_excluded } }

  attr_reader :service, :rulebook, :proof_root

  def use_stand_ins
    Quoting::Events.out = StringIO.new
    @proof_root = Dir.mktmpdir("proof")
    write_proof("rulebook.json", JSON.generate({ version: SecureRandom.hex(8) }))
    { "prover.rb" => "prover", "schema.rb" => "schema", "legacy.rb" => "legacy" }.each { |name, text| write_proof(name, text) }
    @proof_before = Rails.configuration.x.proof
    Rails.configuration.x.proof = { root: proof_root, certificate: "certificate.json", rulebook: "rulebook.json", rulebooks: "rulebook*.json", changes: "changes", prover: ["prover.rb"], schema: ["schema.rb"],
                                    legacy_source: ["legacy*.rb"] }
    @rulebook = sha("rulebook.json")
    Quoting::Rulebook.instance_variable_set(:@legacy_id, nil)
    Quoting::Engines.legacy = ACCEPT
    Quoting::Engines.bound = ->(mismatches:, requests:, alpha:) { requests.zero? ? 1.0 : (mismatches + 3.0) / requests }
    Quoting::Engines.service = Quoting::AppetiteClient.new("http://127.0.0.1:9") # nobody listens there
  end

  def reset_stand_ins
    @service&.stop
    Quoting::Events.out = nil
    %i[legacy service bound carriers].each { |name| Quoting::Engines.public_send(:"#{name}=", nil) }
    Rails.configuration.x.proof = @proof_before
    Quoting::Rulebook.instance_variable_set(:@legacy_id, nil)
    FileUtils.remove_entry(proof_root)
  end

  def start_service(**options)
    @service = Service.new(rulebook)
    Quoting::Engines.service = Quoting::AppetiteClient.new(@service.url, **options)
    @service
  end

  def write_proof(name, text) = File.write(File.join(proof_root, name), text)
  def sha(name) = Digest::SHA256.file(File.join(proof_root, name)).hexdigest

  def write_certificate(file: "certificate.json", **changes)
    write_proof(file, JSON.generate({ equal: true, checked_at: "2026-12-31T00:00:00Z", prover: sha("prover.rb"), schema: sha("schema.rb"),
      legacy_source: sha("legacy.rb"), evaluator_source: "e" * 64, rulebook:, regions: 1, leaves_replayed: 1, **changes }))
  end

  # The next version of the rules, and the proof of what it changes. => its id
  def write_change(version, before: rulebook, **changes)
    write_proof("rulebook_v#{version}.json", JSON.generate({ version:, made: SecureRandom.hex(8) }))
    id = sha("rulebook_v#{version}.json")
    FileUtils.mkdir_p(File.join(proof_root, "changes"))
    write_certificate(file: "changes/#{id}.json", equal: false, before:, rulebook: id, regions: ["state: NY => accept becomes refer"],
                      summary: [{ from: "accept", to: "refer", carriers: ["larkmoor"], regions: 1, example: { quoted_on: Date.new(2026, 12, 31).jd, state: "NY" } }], **changes)
    id
  end

  # Enough clean requests for the bound, counted for this test's own rulebook.
  def add_evidence(agency, carrier, requests: 5_000, mismatches: 0, answered_in_a_row: requests, evaluator_source: "e" * 64)
    within(agency) { Quoting::ShadowTally.create!(carrier: carrier.to_s, rulebook:, evaluator_source:, requests:, mismatches:, answered_in_a_row:) }
  end

  # What a request leaves when it asked the service: one row. Nothing is counted yet. All rows hang on one decision of this agency.
  def write_comparison(agency, carrier, result, evaluator_source: "e" * 64)
    decision = (@compared ||= {})[agency.id] ||= Quoting::Decisions.ensure(agency.id, make_application(agency).id, carriers: ["tarnsey"]).fetch("tarnsey")
    service = { "equal" => decision.answer, "different" => decision.answer.with(outcome: :decline) }[result]
    within(agency) { Quoting::Compared.new(legacy: decision.answer, service:, failure: service ? nil : "none", took_ms: 1).record(decision.id, carrier.to_s, rulebook, evaluator_source) }
  end

  # The counts of this test's own rulebook, with everything that was compared until now.
  def counted(agency, carrier: "larkmoor", evaluator_source: "e" * 64)
    Quoting::Counting.call
    within(agency) { Quoting::ShadowTally.read(carrier:, rulebook:, evaluator_source:) }
  end

  # Moves the switch step by step, with a proof and with evidence.
  def switch_to(agency, carrier, state)
    write_certificate
    add_evidence(agency, carrier) unless state == :shadow || within(agency) { Quoting::ShadowTally.exists?(carrier: carrier.to_s, rulebook:) }
    now = Quoting::Switch.status(agency.id, carrier).state
    until now == state.to_s
      now = Quoting::Switch.forward!(operator(agency), carrier, from: now).state
    end
  end
end
