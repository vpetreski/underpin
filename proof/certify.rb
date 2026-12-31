# frozen_string_literal: true

# Writes the certificates that unlock the switch:
#   reports/certificate.json         the legacy code against rulebook v01: no answer may differ
#   reports/certificates/<id>.json   each later rulebook against the one before it: whose answers change
# Exit code 1 when the first is not equal. Then there is no certificate for a later rulebook either: each compares the
# evaluator with itself, so what is wrong in the evaluator would be on no list. The certificates name the bytes that were proved, see docs/contracts.md.
require "digest"
require "fileutils"
require "json"
require "time"
require_relative "schema"
require_relative "../monolith/packs/appetite/app/public/appetite/legacy"
require_relative "../appetite/lib/appetite/evaluator"

module Proof
  ROOT = File.expand_path("..", __dir__)
  RULEBOOKS = Dir[File.join(ROOT, "appetite/rulebooks/v*.json")].sort.freeze
  FILES = {
    prover: ["prover/lib/**/*.rb"],
    schema: ["proof/schema.rb", "monolith/packs/appetite/app/public/appetite/fields.rb"],
    legacy_source: ["monolith/packs/appetite/app/public/appetite/*.rb"],
    evaluator_source: ["appetite/lib/appetite/evaluator.rb", "appetite/lib/appetite/inputs.rb"]
  }.freeze

  module_function

  def hashes
    FILES.transform_values do |patterns|
      files = patterns.flat_map { |pattern| Dir[File.join(ROOT, pattern)] }.sort
      files.each_with_object(Digest::SHA256.new) { |file, hash| hash << File.binread(file) }.hexdigest
    end
  end

  # The numbers of a rulebook are data, so the prover does not find them in a source file by itself.
  def numbers(value)
    case value
    when Hash then value.values.flat_map { |item| numbers(item) }
    when Array then value.flat_map { |item| numbers(item) }
    when Integer then [value]
    when /\A\d{4}-\d\d-\d\d\z/ then [Date.iso8601(value).jd]
    else []
    end
  end

  def legacy = Underpin::Isolated.run(SCHEMA) { |facts| Appetite::Legacy.decide(facts) }

  def service(file)
    bytes = File.binread(file)
    evaluator = Appetite::Evaluator.new(Appetite::Rulebook.parse(bytes))
    Underpin::Isolated.run(SCHEMA, literals: numbers(JSON.parse(bytes))) { |facts| evaluator.decide(facts) }
  end

  # Each trace is a process of its own; `width` of them run at the same time.
  def trace_all(width)
    jobs = [-> { legacy }, *RULEBOOKS.map { |file| -> { service(file) } }]
    trees = jobs.each_slice(width).flat_map { |some| some.map { |job| Thread.new(&job) }.map(&:value) }
    [trees.first, trees.drop(1)]
  end

  def certificate(before, after, file, **more)
    result = Underpin::Compare.call(before, after)
    witness = result.witness
    {
      equal: result.equal?, checked_at: Time.now.utc.iso8601, **hashes, rulebook: Digest::SHA256.file(file).hexdigest, **more,
      summary: summary(result.regions), regions: result.regions.map(&:to_s), reason_changes: result.reason_changes.size,
      witness: witness && { facts: witness.facts, before: witness.old, after: witness.new },
      paths: [before.tree.size, after.tree.size], leaves_replayed: before.tree.size + after.tree.size
    }
  end

  # What a person reads before signing: each kind of change once, with the number of its regions and one applicant.
  def summary(regions)
    regions.group_by { |region| [region.old, region.new].map { |answer| answer.values_at(:outcome, :field).compact.join(" ") } }.map do |(from, to), some|
      carriers = some.map { |region| region.witness.facts[:carrier] }.uniq
      { from: from, to: to, carriers: carriers, regions: some.size, example: some.first.witness.facts.compact }
    end
  end

  def write(path, certificate)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, "#{JSON.pretty_generate(certificate)}\n")
  end

  def certify(width: Integer(ENV.fetch("WIDTH", "4")), out: File.join(ROOT, "reports"), traced: trace_all(width))
    old, trees = traced
    old = Underpin::Diagram.from(old)
    diagrams = trees.map { |tree| Underpin::Diagram.from(tree) }

    move = certificate(old, diagrams.first, RULEBOOKS.first)
    write(File.join(out, "certificate.json"), move)
    puts "legacy to v01: #{move[:equal] ? "equal for every applicant" : "NOT EQUAL"}, #{move[:paths].join(" and ")} paths"
    unless move[:equal]
      puts move[:regions].first(5)
      FileUtils.rm(Dir[File.join(out, "certificates/*.json")]) # from an earlier run
      return [move, []]
    end

    changes = diagrams.each_cons(2).zip(RULEBOOKS.each_cons(2)).map do |(before, after), (from, to)|
      change = certificate(before, after, to, before: Digest::SHA256.file(from).hexdigest)
      write(File.join(out, "certificates", "#{change[:rulebook]}.json"), change)
      kinds = change[:summary].map { |kind| "#{kind[:carriers].join(", ")} #{kind[:from]} becomes #{kind[:to]} (#{kind[:regions]})" }
      puts "#{File.basename(from, ".json")} to #{File.basename(to, ".json")}: #{kinds.join("; ")}"
      change
    end
    [move, changes]
  end
end

exit(Proof.certify.first[:equal] ? 0 : 1) if $PROGRAM_NAME == __FILE__
