require "underpin/prover"

# An invented rulebook of the size the prover is meant for: 6 carriers, 4 lines, 10 states, 80 class codes, and
# the constructs that legacy code is written with. One run each; the times are those of one machine on one day.
CARRIERS = %i[c1 c2 c3 c4 c5 c6].freeze
STATES = %i[CA FL GA IL NY OH PA TX WA WY].freeze
CLASSES = [*(1..60).map { |i| [2022, (440_000 + i).to_s] }, *(1..19).map { |i| [2017, (450_000 + i).to_s] }, :unknown].freeze
NEVER = { c1: CLASSES[3..5].to_set, c2: CLASSES[10..11].to_set, c4: CLASSES[20..29].to_set, c5: CLASSES[40..59].to_set }.freeze
LINES = { c1: %i[bop gl wc], c2: %i[gl auto wc], c3: %i[gl], c4: %i[bop], c5: %i[bop gl], c6: %i[wc] }.freeze
LIMITS = { c1: 5_000, c2: 3_000, c3: 10_000, c4: 5_000, c5: 4_999, c6: 1_500 }.freeze

SCHEMA = Underpin::Schema.define do
  enum :carrier, CARRIERS
  enum :line, %i[bop gl wc auto]
  enum :state, STATES
  enum :class_code, CLASSES
  boolean :building_cover, missing: true
  boolean :sprinklered, missing: true
  integer :revenue, 0..1_000_000_000, missing: true
  integer :losses, 0..100, missing: true
  integer :years_in_business, 0..200, missing: true
  integer :years_owned, 0..200, missing: true
  valid { |f| f.years_owned.nil? || f.years_in_business.nil? || f.years_owned <= f.years_in_business }
end

ANSWER = ->(outcome, reason, field = nil) { { outcome:, field:, reason: } }

OLD = lambda do |f|
  return ANSWER[:not_offered, :line] unless LINES[f.carrier].include?(f.line)
  return ANSWER[:not_offered, :state] if f.line == :wc && %i[OH WA].include?(f.state)
  return ANSWER[:decline, :class] if NEVER[f.carrier]&.include?(f.class_code)
  return ANSWER[:needs_answer, :blank, :revenue] if f.revenue.nil?
  return ANSWER[:decline, :revenue] if f.revenue / 1000 > LIMITS[f.carrier] * 2
  return ANSWER[:decline, :losses] if f.losses && f.losses > 2
  case f.carrier
  when :c2 then return ANSWER[:refer, :new_owner] if (f.years_owned || 0) < 3
  when :c4 then return ANSWER[:refer, :sprinklers] if f.building_cover && f.sprinklered == false
  end
  f.revenue / 1000 > LIMITS[f.carrier] ? ANSWER[:refer, :revenue] : ANSWER[:accept, :fits]
end

# The same rules written as somebody else would, and then with one wrong boundary.
def rewritten(carrier_with_mistake = nil)
  lambda do |f|
    carrier = f.carrier
    next ANSWER[:not_offered, :line] if (LINES[carrier] & [f.line]).empty?
    next ANSWER[:not_offered, :state] if { wc: %i[OH WA] }.fetch(f.line, []).include?(f.state)
    next ANSWER[:decline, :class] if NEVER.fetch(carrier, []).include?(f.class_code)
    revenue = f.revenue or next ANSWER[:needs_answer, :blank, :revenue]
    limit = LIMITS[carrier] * 1000 + (carrier == carrier_with_mistake ? 0 : 999)
    next ANSWER[:decline, :revenue] if revenue >= LIMITS[carrier] * 2000 + 1000
    next ANSWER[:decline, :losses] unless f.losses.nil? || (0..2).cover?(f.losses)
    next ANSWER[:refer, :new_owner] if carrier == :c2 && (f.years_owned.nil? || f.years_owned <= 2)
    next ANSWER[:refer, :sprinklers] if carrier == :c4 && f.building_cover == true && false == f.sprinklered
    revenue > limit ? ANSWER[:refer, :revenue] : ANSWER[:accept, :fits]
  end
end

def timed
  start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  [yield, Process.clock_gettime(Process::CLOCK_MONOTONIC) - start]
end

lines = ["ruby #{RUBY_VERSION} #{RUBY_PLATFORM}, one run each, written by `rake bench`", ""]
note = ->(what, seconds, detail) { lines << format("%-34s %7.2f s  %s", what, seconds, detail) }

old, seconds = timed { Underpin::Trace.run(SCHEMA, &OLD) }
note["trace, legacy style", seconds, "#{old.size} paths, each run twice, #{old.replays} replays"]
strict, seconds = timed { Underpin::Isolated.run(SCHEMA, &OLD) }
note["the same, isolated process", seconds, "#{strict.size} paths"]
new, seconds = timed { Underpin::Trace.run(SCHEMA, &rewritten) }
note["trace, rewritten", seconds, "#{new.size} paths"]
wrong, = timed { Underpin::Trace.run(SCHEMA, &rewritten(:c5)) }

(one, other, third), seconds = timed { [old, new, wrong].map { |tree| Underpin::Diagram.from(tree) } }
note["three diagrams", seconds, "#{one.size}, #{other.size} and #{third.size} nodes"]
same, seconds = timed { Underpin::Compare.call(one, other) }
note["compare, no mistake", seconds, "equal: #{same.equal?}, same root: #{one.root.equal?(other.root)}"]
different, seconds = timed { Underpin::Compare.call(one, third) }
note["compare, one wrong boundary", seconds, "equal: #{different.equal?}, #{different.regions.size} region(s)"]
lines << "  first applicant it hurts: #{different.witness.facts}"
_, seconds = timed { 100.times { |i| Underpin::Bound.upper(mismatches: i % 5, requests: 100_000 + i) } }
note["100 readings of the bound", seconds, "100,000 requests"]

File.write(File.expand_path("results.txt", __dir__), "#{lines.join("\n")}\n")
puts lines
