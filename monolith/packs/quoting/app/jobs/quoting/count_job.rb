# frozen_string_literal: true

module Quoting
  class CountJob < Access::Job
    def perform = Counting.call(wait: false)
  end
end
