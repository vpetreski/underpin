# frozen_string_literal: true

require_relative "lib/appetite/service"

$stdout.sync = true
run Appetite::Service.load
