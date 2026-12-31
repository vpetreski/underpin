# frozen_string_literal: true

module Web
  # Whose answers a new version of the rules changes, and the button for the person who agrees.
  class RuleChangesController < BaseController
    def show
      @change = Quoting::RuleChanges.find(actor, params[:id])
    end

    def approve
      Quoting::RuleChanges.approve!(actor, params[:id], digest: params[:digest])
      redirect_to rule_change_path(params[:id])
    end
  end
end
