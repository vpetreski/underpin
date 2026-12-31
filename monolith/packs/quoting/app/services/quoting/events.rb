# frozen_string_literal: true

module Quoting
  # What the alarms listen for: one line of JSON on standard output, see the contract, "Events". Not through the logger of
  # Rails, which puts the id of the request in front. Ids and words of the switch only, nothing about an applicant.
  module Events
    class << self
      attr_writer :out

      # Whatever is wrong with the log, the work goes on. When no line arrives at all, an alarm fires.
      def write(event, **facts)
        out = @out || $stdout
        out.write("#{JSON.generate({ event:, **facts })}\n")
        out.flush
      rescue StandardError
        nil
      end
    end
  end
end
