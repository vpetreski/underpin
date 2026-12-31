# frozen_string_literal: true

require_relative "routes"

# ../underpin switch and back: one step for the routes that were named, then what the switch looks like.
# The lever is asked with the state that is seen here, as an operator would.
command, agency, carrier = ARGV
routes = Routes.new(DatabaseCheck.new)
agencies = agency.nil? || agency == "all" ? Lever::AGENCIES : [agency]
carriers = carrier.nil? || carrier == "all" ? Lever::CARRIERS : [carrier]
abort "The agencies are #{Lever::AGENCIES.join(" and ")}." unless (agencies - Lever::AGENCIES).empty?
abort "The carriers are #{Lever::CARRIERS.join(", ")}." unless (carriers - Lever::CARRIERS).empty?

refused = 0
unless command == "status"
  routes.every(carriers, agencies).each do |route|
    before = routes.state(*route)
    answer = routes.lever.public_send(command, *route, before)
    refused += 1 if answer[:refused]
    puts "#{route.join(" / ").ljust(20)} #{answer[:refused] ? "stays at #{before}. #{answer[:message]}" : "#{before} -> #{answer[:routes].first[:state]}"}"
  end
  puts
end
puts routes.table
routes.lever.close
exit(refused.zero? ? 0 : 3)
