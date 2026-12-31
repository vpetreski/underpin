# frozen_string_literal: true

require_relative "boot"
require "rails"
%w[active_model active_job active_record action_controller action_view rails/test_unit].each { |part| require "#{part}/railtie" }
Bundler.require(*Rails.groups)

module Monolith
  class Application < Rails::Application
    config.load_defaults 8.1
    config.time_zone = "UTC"

    # Every pack brings its own folders. What other packs may use lies in app/public.
    %w[public models services jobs].each do |folder|
      Dir[root.join("packs/*/app/#{folder}")].each { |path| config.paths.add path, eager_load: true }
    end

    # The migrations are the only description of the database: row-level security does not fit into schema.rb.
    config.active_record.dump_schema_after_migration = false
    config.active_record.maintain_test_schema = false
    config.active_job.queue_adapter = :solid_queue
    config.solid_queue.connects_to = { database: { writing: :queue } }

    # Where the proof lies and which bytes it is about. See config/proof.yml.
    config.x.proof = config_for(:proof)
    config.x.appetite_url = ENV.fetch("APPETITE_URL", "http://127.0.0.1:7510")
  end
end
