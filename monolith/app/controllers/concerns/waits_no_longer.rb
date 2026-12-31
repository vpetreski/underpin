# frozen_string_literal: true

# Somebody else held a row for longer than `lock_timeout`, for example a step back of the switch. Nothing was stored, so the same
# request can be sent again. Every door says so in its own words.
module WaitsNoLonger
  extend ActiveSupport::Concern

  included do
    rescue_from(ActiveRecord::LockWaitTimeout) do
      response.headers["Retry-After"] = "1"
      rescue_with_handler(Access::Refused.new(:unavailable, :try_again, "Somebody else is changing this at the moment. Nothing was stored. Try again."))
    end
  end
end
