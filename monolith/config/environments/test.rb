# frozen_string_literal: true

Rails.application.configure do
  config.enable_reloading = false
  config.eager_load = true
  config.consider_all_requests_local = false
  config.action_dispatch.show_exceptions = :rescuable
  config.action_controller.allow_forgery_protection = true
  config.cache_store = :null_store
  config.active_job.queue_adapter = :test
  config.active_support.deprecation = :raise
  config.log_level = :warn
end
