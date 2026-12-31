# frozen_string_literal: true

require "net/http"
require "securerandom"

module Agents
  # The only way from here to the monolith. A person's token goes to `exchange` and nowhere else. What comes back is what
  # API v2 is called with.
  class Monolith
    # The exchange said no. `code` is its word for why.
    class Refused < StandardError
      attr_reader :code

      def initialize(code, message)
        @code = code
        super(message)
      end
    end

    # No answer, or none that can be read. After a change that means: nobody knows whether it was made.
    class Silent < StandardError; end

    GRANT = "urn:ietf:params:oauth:grant-type:token-exchange"
    ACCESS_TOKEN = "urn:ietf:params:oauth:token-type:access_token"
    AUDIENCE = "underpin:v2"
    LOST = [SystemCallError, SocketError, IOError, Timeout::Error, OpenSSL::SSL::SSLError, Net::HTTPBadResponse, Net::ProtocolError, JSON::ParserError].freeze

    def initialize(url, id:, secret:)
      @url = URI(url)
      @id = id
      @secret = secret
    end

    # => a token for API v2 with these scopes and no others (RFC 8693)
    def exchange(person_token, scopes)
      request = Net::HTTP::Post.new("/oauth/token")
      request.basic_auth(@id, @secret)
      request.set_form_data(grant_type: GRANT, subject_token: person_token, subject_token_type: ACCESS_TOKEN, audience: AUDIENCE, scope: scopes.join(" "))
      status, answer = send_out(request)
      raise Silent, "the exchange answered #{status}" if status >= 500
      raise Refused.new(answer["error"].to_s, answer["error_description"].to_s) unless status == 200

      answer.fetch("access_token")
    end

    # => [status, answer]
    def call(token, method, path, body = nil, key: SecureRandom.uuid)
      request = Net::HTTP.const_get(method).new("/api/v2/#{path}", { "Authorization" => "Bearer #{token}", "Content-Type" => "application/json", "Idempotency-Key" => key })
      request.body = JSON.generate(body) if body
      status, answer = send_out(request)
      raise Silent, "API v2 answered #{status}" if status >= 500

      [status, answer]
    end

    # Whoever prints this object does not print the secret.
    def inspect = "#<#{self.class.name} #{@url} as #{@id}>"

    private

    def send_out(request)
      answer = Net::HTTP.start(@url.host, @url.port, use_ssl: @url.scheme == "https", open_timeout: 2, read_timeout: 10, write_timeout: 5) { |http| http.request(request) }
      [answer.code.to_i, answer.body.to_s.empty? ? {} : JSON.parse(answer.body)]
    rescue *LOST => e
      raise Silent, e.class.name
    end
  end
end
