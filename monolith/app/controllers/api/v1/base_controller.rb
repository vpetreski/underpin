# frozen_string_literal: true

module Api
  module V1
    # Written for this repository to behave like an API of many years ago: every answer is a 200, money is text with a
    # dollar sign, dates are American, and errors have numbers. Clients live on exactly that, so tests freeze it. It has
    # no rules of its own: whatever may not happen is refused behind it.
    class BaseController < ActionController::API
      # RFC 9745 and RFC 8594. Deprecated since 1 January 2027, gone after 31 December 2027.
      DEPRECATION = {
        "Deprecation" => "@#{Time.utc(2027, 1, 1).to_i}", "Sunset" => Time.utc(2027, 12, 31, 23, 59, 59).httpdate,
        "Link" => '</api/v2>; rel="successor-version"'
      }.freeze
      ERRORS = { unauthenticated: "E401", forbidden: "E403", not_found: "E404", conflict: "E409", invalid: "E100", unavailable: "E503" }.freeze

      before_action { DEPRECATION.each { |name, value| response.headers[name] = value } }
      before_action :authenticate
      rescue_from(Access::Refused) { |refused| failure(ERRORS.fetch(refused.kind), refused.message) }
      include WaitsNoLonger
      rescue_from(ActionDispatch::Http::Parameters::ParseError) { failure("E100", "Bad request") }

      private

      attr_reader :actor

      def authenticate
        @actor = Access::Tokens.verify(request.headers["X-Auth-Token"], audience: :v1)
        raise Access::Refused.new(:unauthenticated, :session_ended, "Session expired") unless Access::Sessions.live?(@actor)
      end

      def success(**body) = render(json: { success: true, **body })
      def failure(code, message) = render(json: { success: false, error_code: code, error: message })
      def money(dollars) = dollars && "$#{ActiveSupport::NumberHelper.number_to_delimited(dollars)}.00"
      def day(date) = date&.strftime("%m/%d/%Y")
    end
  end
end
