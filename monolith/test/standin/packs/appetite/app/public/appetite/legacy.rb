# frozen_string_literal: true

module Appetite
  module Legacy
    def self.decide(facts)
      case facts.carrier
      when :dunmarrow then { outcome: :refer, field: nil, reason: :surplus_lines }
      when :tarnsey then { outcome: :not_offered, field: nil, reason: :line_not_written }
      else
        next_question = :revenue if facts.revenue.nil?
        next_question ? { outcome: :needs_answer, field: next_question, reason: :answer_missing } : { outcome: :accept, field: nil, reason: :within_appetite }
      end
    end
  end
end
