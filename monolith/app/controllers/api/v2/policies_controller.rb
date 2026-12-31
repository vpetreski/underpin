# frozen_string_literal: true

module Api
  module V2
    class PoliciesController < BaseController
      def create
        once { [201, present(Policies::Bind.call(actor:, quote_id: params[:id], confirmation: body["confirmation"]))] }
      end

      def show = render(json: present(Policies::Register.find(actor, params[:id])))

      private

      def present(policy) = policy.to_h.merge(bound_at: policy.bound_at.iso8601, issued_at: policy.issued_at&.iso8601)
    end
  end
end
