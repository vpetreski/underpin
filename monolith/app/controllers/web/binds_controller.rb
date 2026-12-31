# frozen_string_literal: true

module Web
  # The page on which a person reads what they are about to bind, and the button.
  class BindsController < BaseController
    def new
      @quote = Quoting::Quotes.find(actor, params[:id])
      @business_name = Intake::Applications.find(actor, @quote.application_id).business_name
      @confirmation = Policies::Confirmation.issue(actor, @quote)
      respond_to do |format|
        format.html
        format.json { render json: { confirmation: @confirmation, quote_id: @quote.id, premium: @quote.premium, version: @quote.version } }
      end
    end

    def create
      policy = Policies::Bind.call(actor:, quote_id: params[:id], confirmation: params[:confirmation])
      redirect_to application_path(policy.application_id)
    end
  end
end
