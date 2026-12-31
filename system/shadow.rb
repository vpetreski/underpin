# frozen_string_literal: true

require "fileutils"
require_relative "journeys"
require_relative "routes"

# ../underpin shadow: every route that is still at the legacy code goes to the shadow, and two agencies work until the
# comparisons are enough for all six carriers. Ctrl-C stops it; what was compared until then stays counted.
$stdout.sync = true
routes = Routes.new(DatabaseCheck.new)
waiting = routes.every.select { |route| routes.state(*route) == "legacy" }
refused = routes.move(:forward, "legacy", routes: waiting).select { |_, answer| answer[:refused] }
abort refused.map { |route, answer| "#{route.join(" / ")}: #{answer[:message]}" }.join("\n") if refused.any?
puts "#{waiting.size} routes moved to the shadow: the legacy code answers, the service is asked afterwards"

# No carrier gets comparisons once everybody is at the service of a later rulebook, so there is a limit.
rate = Float(ENV.fetch("RATE", "20"))
load = Load.new
journeys = Journeys.new(load, seed: Random.new_seed % 1_000_000_000)
load.start(rate) { |number, due| journeys.begin(number, due) }
limit = Load.now + 4_741 / rate * 3 + 60
sleep 10 while (enough = routes.evidence.values.all?(&:holds?)) == false && Load.now < limit && puts(routes.table, "").nil?
load.finish
journeys.close
evidence = routes.evidence
puts routes.table, "", enough ? "The bound holds for every carrier. ./underpin switch takes the next step." : "The bound does not hold for every carrier."
FileUtils.mkdir_p("/tmp/out")
File.write("/tmp/out/results.json", JSON.generate(
  shadow_bound: { pass: enough && journeys.log.failures.empty?, requests_sent: journeys.log.all.size, requests_failed: journeys.log.failures.size,
                  carriers: evidence.transform_values { |seen| { requests: seen.requests, mismatches: seen.mismatches, at_most: seen.bound.round(6) } } }
))
exit(enough ? 0 : 1)
