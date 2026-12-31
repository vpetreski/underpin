# frozen_string_literal: true

module Web
  # Whose answers a new version of the rules changes, and the button for the person who agrees.
  class RuleChangesController < BaseController
    helper_method :readable

    def show
      @change = Quoting::RuleChanges.find(actor, params[:id])
      @may_approve = Access::Roles.held?(actor, Access::Roles::RULES_APPROVER) && !@change.approvers.include?(actor.user_id)
    end

    def approve
      Quoting::RuleChanges.approve!(actor, params[:id], digest: params[:digest])
      redirect_to rule_change_path(params[:id])
    end

    private

    # The proof counts days (Julian day numbers); a person reads dates.
    def readable(applicant)
      applicant.map { |name, value| "#{name}: #{name.end_with?("_on") && value.is_a?(Integer) ? Date.jd(value).iso8601 : value}" }.join(", ")
    end
  end
end
