module Underpin
  # An Exception and not a StandardError: legacy code is full of `rescue => e`, and a refusal that is
  # swallowed there would come out as an answer.
  class NotProvable < ::Exception
    attr_reader :field, :operation, :line

    def initialize(why = "not provable", field: nil, operation: nil, line: nil)
      @why, @field, @operation, @line = why, field, operation, line
      super([field && "field #{field}", operation && "operation #{operation}", line && "at #{line}", why].compact.join(", "))
    end

    # What crosses the pipe from the isolated process. An exception itself drags its backtrace along.
    def to_h = { why: @why, field:, operation:, line: }

    LIBRARY = "#{File.dirname(__FILE__)}/"

    # The line of the traced code: the nearest frame that is neither this library nor Ruby's own.
    def self.traced_line
      frame = caller_locations.find { |l| !l.path.start_with?(LIBRARY, "<internal:") }
      frame && "#{frame.path}:#{frame.lineno}"
    end

    def self.line_of(method) = method.source_location&.first(2)&.join(":")
  end
end
