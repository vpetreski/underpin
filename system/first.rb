# frozen_string_literal: true

require_relative "journeys"

# The first applications of a new system, so that the pages are not empty. Over HTTP, like everybody else's.
load = Load.new(workers: 8)
journeys = Journeys.new(load)
50.times { |number| load.at(Load.now + number * 0.1) { journeys.begin(number, Load.now) } }
sleep 5
load.finish
journeys.close
abort "failed: #{journeys.log.failures.map { |one| [one.kind, one.failure] }.uniq}" if journeys.log.failures.any?
puts "#{journeys.asked.size} applications in two agencies"
