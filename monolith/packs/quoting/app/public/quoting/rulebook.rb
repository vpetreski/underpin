# frozen_string_literal: true

module Quoting
  # Rulebooks are known by the hash of their bytes. The first one says what the legacy code says, so an answer of the
  # legacy code is stored with its id.
  module Rulebook
    class << self
      def legacy_id = @legacy_id ||= Digest::SHA256.file(File.join(proof[:root], proof[:rulebook])).hexdigest

      # Read again each time: this is asked when the switch moves.
      def here?(id) = Dir[File.join(proof[:root], proof[:rulebooks])].any? { |file| Digest::SHA256.file(file).hexdigest == id }

      private

      def proof = Rails.configuration.x.proof
    end
  end
end
