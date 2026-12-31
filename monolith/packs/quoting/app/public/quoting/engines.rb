# frozen_string_literal: true

module Quoting
  # The four things this pack does not own. Each can be replaced by a stand-in.
  module Engines
    class << self
      attr_writer :legacy, :service, :bound, :carriers

      # The method inside the monolith: facts in, answer out, no clock and no database.
      def legacy = @legacy || Appetite::Legacy.method(:decide)
      def service = @service || AppetiteClient.new(Rails.configuration.x.appetite_url)
      def bound = @bound || prover_bound
      def carriers = @carriers || SimulatedCarriers::ALL

      private

      def prover_bound
        require File.join(Rails.configuration.x.proof[:root], "prover/lib/underpin/bound")
        Underpin::Bound.method(:upper)
      end
    end
  end
end
