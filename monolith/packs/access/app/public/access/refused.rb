# frozen_string_literal: true

module Access
  # A "no" that the caller may read. Every door turns it into its own words.
  class Refused < StandardError
    KINDS = %i[unauthenticated forbidden not_found conflict invalid unavailable].freeze

    attr_reader :kind, :code, :field

    def initialize(kind, code, message, field: nil)
      raise ArgumentError, "no such kind" unless KINDS.include?(kind)

      @kind = kind
      @code = code
      @field = field
      super(message)
    end
  end
end
