# frozen_string_literal: true

require "json"

# What `infra/run fast` and `infra/run kind` said, as two keys for reports/results.json. Reads their two JSON answers, prints JSON.
said = ARGV.map { |file| File.empty?(file) ? {} : JSON.parse(File.read(file)) }.reduce(:merge)
passed = ->(*names) { names.all? { |name| said.dig(name, "pass") == true } }
kind = said.fetch("infra_kind", {})
puts JSON.generate(
  terraform_tests: { pass: passed.("infra_terraform", "infra_chart", "infra_faults"), tests: said.dig("infra_terraform", "passed"), planted_mistakes_caught: said.dig("infra_faults", "caught") },
  helm_on_kind: { pass: passed.("infra_kind"), requests: kind["requests"], failed: kind["failed"] }
)
