# frozen_string_literal: true

module Api
  module V2
    class ApplicationsController < BaseController
      def create = once { [201, present(Intake::Applications.create(actor, body))] }
      def show = render(json: present(Intake::Applications.find(actor, params[:id])))
      def update = render(json: present(Intake::Applications.change(actor, params[:id], body)))

      private

      def present(application)
        { id: application.id, version: application.version, bound: application.closed, business_name: application.business_name, **application.answers }
      end
    end
  end
end
