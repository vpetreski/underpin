# frozen_string_literal: true

module Api
  module V1
    class PoliciesController < BaseController
      def bind
        policy = Policies::Bind.call(actor:, quote_id: params[:QuoteID], confirmation: params[:ConfirmationCode])
        success(PolicyID: policy.id, BinderNo: policy.binder_number, Status: "BOUND")
      end

      def show
        policy = Policies::Register.find(actor, params[:id])
        success(PolicyID: policy.id, BinderNo: policy.binder_number, PolicyNo: policy.policy_number.to_s, Carrier: policy.carrier.upcase,
                Premium: money(policy.premium), EffDate: day(policy.effective_on), Status: policy.status.upcase)
      end
    end
  end
end
