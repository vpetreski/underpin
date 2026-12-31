# frozen_string_literal: true

require_relative "lib/agents"

$stdout.sync = true
run Agents.app(ENV)
