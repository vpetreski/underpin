# frozen_string_literal: true

require_relative "lib/appetite/service"

$stdout.sync = true
service = Appetite::Service.load
# Two seconds for every answer. The monolith waits half a second.
run(lambda do |env|
  sleep 2 if env["PATH_INFO"] == "/v1/decisions"
  service.call(env)
end)
