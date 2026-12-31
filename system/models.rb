# frozen_string_literal: true

require "json"

# What spec/check.sh found, as two keys for reports/results.json. Reads reports/spec, prints JSON.
models = Dir["reports/spec/*.json"].reject { |file| file.end_with?("/all.json") }.map { |file| JSON.parse(File.read(file)) }
holds, broken = models.partition { |model| model["expected"].start_with?("No error") }
all = JSON.parse(File.read("reports/spec/all.json"))["pass"]
reached, broken = broken.partition { |model| model["meaning"].start_with?("reachable") } # worth reaching, and not a mistake
puts JSON.generate(
  tla_model: { pass: all && holds.any? && holds.all? { |model| model["pass"] }, models: holds.size, worth_reaching: reached.size, states: holds.sum { |model| model["generated"] } },
  tla_broken_variants_fail: { pass: broken.any? && broken.all? { |model| model["pass"] }, models: broken.size }
)
