# frozen_string_literal: true

module Intake
  # An application as other packs see it. `answers` are the fields as they were given.
  class Application < Data.define(:id, :business_name, :version, :closed, :answers)
    def line = answers[:line]
    def state = answers[:state]
    def effective_on = answers[:effective_on]

    # What a carrier's rules get. `quoted_on` is a field like the others: no rule reads the clock.
    def applicant(carrier:, quoted_on:) = answers.merge(carrier: carrier.to_sym, quoted_on:)
  end
end
