# frozen_string_literal: true

module Web
  # A short-lived token for the person who is signed in here, or, with `audience=agents` and `agent`, one to hand to that
  # agent. `scope` gives it less than everything an agent may have.
  class ApiTokensController < BaseController
    def create
      audience = Access::Tokens::AUDIENCES.keys.find { |name| name.to_s == params[:audience] } || (return head(:bad_request))
      token = Access::Tokens.for_person(actor, audience:, agent: params[:agent].presence&.to_s, scopes: params[:scope]&.to_s&.split)
      render json: { access_token: token, token_type: "Bearer", expires_in: Access::Tokens::PERSON_LIFE.to_i }
    end
  end
end
