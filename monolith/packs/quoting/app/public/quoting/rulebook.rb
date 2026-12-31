# frozen_string_literal: true

module Quoting
  # The rulebook the monolith works with, known by the hash of its bytes.
  module Rulebook
    class << self
      def current_id = @current_id ||= Digest::SHA256.file(path).hexdigest

      def path = File.join(Rails.configuration.x.proof[:root], Rails.configuration.x.proof[:rulebook])
    end
  end
end
