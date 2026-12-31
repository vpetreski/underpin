# frozen_string_literal: true

require "net/http"

module Quoting
  # The extracted service. It has half a second after the connection is made. Whatever is not a clear answer, from the evaluator and for the rulebook
  # that were proved, is a failure; the caller then has the legacy answer.
  class AppetiteClient
    class Failed < StandardError; end

    OUTCOMES = %w[accept refer decline not_offered needs_answer].freeze
    WORD = /\A[a-z][a-z0-9_]{0,60}\z/

    def initialize(url, open_timeout: 0.2, read_timeout: 0.5)
      @uri = URI.join(url, "/v1/decisions")
      @open_timeout = open_timeout
      @read_timeout = read_timeout
      # The limit of Net::HTTP is for each piece that arrives. One byte after the other would never reach it.
      @deadline = open_timeout + read_timeout
    end

    # => [Answer, evaluator_source]
    def decide(rulebook:, facts:, evaluator_source: nil)
      Access::Tenancy.outside!
      body = parse(post(JSON.generate(rulebook:, facts: facts.to_h)))
      raise Failed, "answered for another rulebook" unless body["rulebook"] == rulebook
      raise Failed, "another evaluator answered" if evaluator_source && body["evaluator_source"] != evaluator_source

      [answer(body), body["evaluator_source"]]
    end

    private

    def post(body)
      response = Timeout.timeout(@deadline) do
        Net::HTTP.start(@uri.host, @uri.port, use_ssl: @uri.scheme == "https", open_timeout: @open_timeout,
                        read_timeout: @read_timeout, write_timeout: @read_timeout, max_retries: 0) do |http|
          http.post(@uri.path, body, "Content-Type" => "application/json")
        end
      end
      raise Failed, "answered #{response.code}" unless response.is_a?(Net::HTTPOK)

      response.body
    rescue SystemCallError, SocketError, IOError, Timeout::Error, OpenSSL::SSL::SSLError, Net::ProtocolError, Net::HTTPBadResponse => e
      raise Failed, e.class.name
    end

    def parse(text)
      body = JSON.parse(text)
      body.is_a?(Hash) ? body : raise(Failed, "not an answer")
    rescue JSON::ParserError
      raise Failed, "not JSON"
    end

    def answer(body)
      outcome, field, reason = body.values_at("outcome", "field", "reason")
      clear = OUTCOMES.include?(outcome) && WORD.match?(reason.to_s) && (outcome == "needs_answer") == WORD.match?(field.to_s)
      raise Failed, "not an answer" unless clear

      Answer.new(outcome: outcome.to_sym, field: field&.to_sym, reason: reason.to_sym)
    end
  end
end
