# frozen_string_literal: true

module Web
  # The web app of a signed-in person. It knows cookies only: a bearer token, of an agent or of anyone, means nothing here.
  class BaseController < ActionController::Base
    protect_from_forgery with: :exception
    layout "web"
    before_action :require_person
    before_action { response.headers["Cache-Control"] = "no-store" }
    content_security_policy { |policy| policy.default_src(:none); policy.style_src(:self, :unsafe_inline); policy.form_action(:self); policy.frame_ancestors(:none); policy.base_uri(:none) }
    rescue_from(Access::Refused) { |refused| refuse(refused) }
    include WaitsNoLonger

    helper_method :actor

    private

    def actor = @actor ||= Access::Sessions.resume(session[:tenant_id], session[:token])

    def require_person
      return if actor

      request.format.json? ? head(:unauthorized) : redirect_to(sign_in_path)
    end

    def refuse(refused)
      status = Api::V2::BaseController::STATUS.fetch(refused.kind)
      respond_to do |format|
        format.html { render "web/refused", locals: { refused: }, status: }
        format.json { render json: { code: refused.code, detail: refused.message }, status: }
      end
    end
  end
end
