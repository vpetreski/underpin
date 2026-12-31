# frozen_string_literal: true

module Web
  class SessionsController < BaseController
    skip_before_action :require_person, only: %i[new create]
    rate_limit to: 10, within: 3.minutes, only: :create

    def new; end

    def create
      signed_in, token = Access::Sessions.sign_in(agency: params[:agency], email: params[:email], password: params[:password])
      return render(:new, status: :unprocessable_content, locals: { failed: true }) unless signed_in

      reset_session
      session[:tenant_id] = signed_in.tenant_id
      session[:token] = token
      redirect_to root_path
    end

    def destroy
      Access::Sessions.sign_out(actor)
      reset_session
      redirect_to sign_in_path
    end
  end
end
