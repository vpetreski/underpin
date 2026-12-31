# frozen_string_literal: true

module Api
  module V2
    class QuotesController < BaseController
      # 202: the carriers are asked after this answer. What they say is read with GET.
      def create
        wanted = body.symbolize_keys
        unknown = (wanted.keys - %i[cover_limit deductible]).first
        raise Access::Refused.new(:invalid, :field_unknown, "#{unknown} is not a field here.", field: unknown) if unknown

        decisions = Quoting::Quotes.prepare(actor, params[:id])
        once { [202, { carriers: Quoting::Quotes.request(actor, params[:id], decisions, **wanted).map(&:to_h) }] }
      end

      def appetite = render(json: { carriers: Quoting::Quotes.appetite(actor, params[:id]).map(&:to_h) })
      def index = render(json: { quotes: Quoting::Quotes.for_application(actor, params[:id]).map { |quote| present(quote) } })
      def show = render(json: present(Quoting::Quotes.find(actor, params[:id])))

      private

      def present(quote) = quote.to_h.merge(expires_at: quote.expires_at.iso8601)
    end
  end
end
