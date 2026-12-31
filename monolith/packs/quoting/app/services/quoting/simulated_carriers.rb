# frozen_string_literal: true

module Quoting
  # Six carriers that do not exist, with the manners of real ones: they time out, they time out after the work was
  # done, they answer twice, and one corrects its price in the second answer. No randomness: the reference decides.
  module SimulatedCarriers
    class TimedOut < StandardError; end

    # `id` is the carrier's own number for the quote, `revision` counts its corrections.
    CarrierAnswer = Data.define(:id, :revision, :premium)
    Asked = Data.define(:reference, :attempt, :outcome, :line, :answers, :cover_limit, :deductible)

    # Dollars for 1,000 dollars of the base, and the least a policy costs.
    RATES = { bop: [4, 500], gl: [3, 400], wc: [18, 750], auto: [40, 1_200] }.freeze

    class << self
      def premium(asked, factor)
        rate, least = RATES.fetch(asked.line)
        base = asked.answers[asked.line == :wc ? :payroll : :revenue] || 0
        cover = 100 + (asked.cover_limit / 1_000_000) * 5 - [asked.deductible / 1_000, 10].min
        [base / 1_000 * rate * factor * cover / 10_000, least].max
      end

      # An underwriter has to look at a referral, so there is no price yet.
      def answer(asked, factor, revision: 1, change: 0)
        price = asked.outcome == :accept ? premium(asked, factor) + change : nil
        CarrierAnswer.new(id: "Q-#{asked.reference}", revision:, premium: price)
      end

      def every_third?(asked) = asked.reference.sum % 3 == 0
    end

    ALL = {
      "larkmoor" => ->(asked) { [answer(asked, 95)] },
      "quillhaven" => lambda { |asked|
        raise TimedOut if asked.attempt == 1 && every_third?(asked)

        [answer(asked, 110)]
      },
      "dunmarrow" => ->(asked) { [answer(asked, 160)] },
      "fennimoor" => ->(asked) { [answer(asked, 100)] * 2 },
      "velloway" => ->(asked) { [answer(asked, 90), answer(asked, 90, revision: 2, change: 25)] },
      "tarnsey" => lambda { |asked|
        raise TimedOut if asked.attempt == 1

        [answer(asked, 100)] * 2
      }
    }.freeze
  end
end
