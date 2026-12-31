# frozen_string_literal: true

module Web
  class ApplicationsController < BaseController
    def index
      @applications = Intake::Applications.list(actor)
    end

    def show
      @application = Intake::Applications.find(actor, params[:id])
      @quotes = Quoting::Quotes.for_application(actor, @application.id)
      @policy = Policies::Register.for_application(actor, @application.id)
    end

    def quotes
      @lines = Quoting::Quotes.request(actor, params[:id], Quoting::Quotes.prepare(actor, params[:id]))
      show
      render :show
    end
  end
end
