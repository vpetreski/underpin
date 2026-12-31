# frozen_string_literal: true

module Underpin
  # Stands in for the prover's bound, for clean traffic only.
  module Bound
    def self.upper(mismatches:, requests:, alpha: 0.05) = mismatches.zero? && requests.positive? ? 1 - (alpha / (requests + 1))**(1.0 / requests) : 1.0
  end
end
