# frozen_string_literal: true

Rails.application.configure do
  config.enable_reloading = false
  config.eager_load = true
  config.consider_all_requests_local = false
  config.cache_store = :memory_store
  config.assume_ssl = ENV["ASSUME_SSL"] != "0"
  config.force_ssl = ENV["ASSUME_SSL"] != "0"
  config.ssl_options = { redirect: { exclude: ->(request) { request.path == "/up" } } }
  config.hosts = ENV.fetch("ALLOWED_HOSTS", "").split(",")
  config.host_authorization = { exclude: ->(request) { request.path == "/up" } }
  config.log_tags = [:request_id]
  config.logger = ActiveSupport::TaggedLogging.logger($stdout)
  config.log_level = :info
  config.active_support.report_deprecations = false
  config.active_record.attributes_for_inspect = [:id]
end
