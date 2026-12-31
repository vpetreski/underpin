# frozen_string_literal: true

require "json"
require "time"

# Puts what one command measured into reports/results.json, and touches no other key.
# Input: the file as it is, a line "---", the new keys. Output: the new file.
old, new = $stdin.read.split("\n---\n", 2).map { |text| text.strip.empty? ? {} : JSON.parse(text) }
new.transform_values! { |facts| { "pass" => facts.fetch("pass"), "command" => ARGV.join(" "), "at" => Time.now.utc.iso8601, **facts } }
puts JSON.pretty_generate(old.merge(new).sort.to_h)
