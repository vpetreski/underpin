# frozen_string_literal: true

module Web
  # A short-lived API token for the person who is signed in here. With `agent` it also names the one agent that may
  # exchange it for a token of its own.
  class ApiTokensController < BaseController
    def create
      audience = Access::Tokens::AUDIENCES.keys.find { |name| name.to_s == params[:audience] } || (return head(:bad_request))
      token = Access::Tokens.for_person(actor, audience:, agent: params[:agent].presence&.to_s)
      render json: { access_token: token, token_type: "Bearer", expires_in: Access::Tokens::PERSON_LIFE.to_i }
    end
  end
end
