# frozen_string_literal: true

require "json"
require "securerandom"
require_relative "evaluator"

module Appetite
  # The HTTP contract as a Rack application. It holds every published rulebook and answers with exactly the one
  # it is asked for. The log has no applicant data: which rulebook, which carrier, which outcome, how long.
  class Service
    MAX_BYTES = 16_384
    RULEBOOKS = File.expand_path("../../rulebooks", __dir__)
    REQUEST_ID = /\A[A-Za-z0-9._-]{1,64}\z/

    # An answer that is not a decision. `code` is for programs, `title` for people.
    class Problem < StandardError
      attr_reader :status, :body, :headers

      def initialize(status, code, title, headers: {}, **more)
        @status = status
        @headers = headers
        @body = { title: title, status: status, code: code, **more }
        super(title)
      end
    end

    def self.load(directory = RULEBOOKS, log: $stdout)
      files = Dir[File.join(directory, "v*.json")]
      raise ArgumentError, "no rulebooks in #{directory}" if files.empty?

      new(files.map { |file| Rulebook.parse(File.binread(file)) }, log: log)
    end

    def initialize(rulebooks, log: $stdout)
      @evaluators = rulebooks.to_h { |rulebook| [rulebook.id, Evaluator.new(rulebook)] }.freeze
      @log = log
    end

    def call(env)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      given = env["HTTP_X_REQUEST_ID"].to_s
      request_id = given.match?(REQUEST_ID) ? given : SecureRandom.uuid
      entry = { request_id: request_id }
      status, headers, body = respond(env, entry)
      unless entry[:quiet]
        took = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1_000).round(2)
        write(**entry, status: status, ms: took)
      end
      [status, { "content-type" => "application/json", "x-request-id" => request_id, **headers }, [JSON.generate(body)]]
    end

    private

    def respond(env, entry)
      [200, {}, route(env, entry)]
    rescue Problem => problem
      entry[:problem] = problem.body[:code]
      [problem.status, { "content-type" => "application/problem+json", **problem.headers }, problem.body]
    rescue StandardError => error
      # The class and the place, not the message: a message can repeat what was sent.
      entry.merge!(problem: "internal", error: error.class.name, at: error.backtrace&.first)
      [500, { "content-type" => "application/problem+json" }, { title: "Internal error", status: 500, code: "internal" }]
    end

    def route(env, entry)
      case env["PATH_INFO"]
      when "/v1/decisions"
        allow(env, "POST")
        decide(env, entry)
      when "/healthz"
        allow(env, "GET", "HEAD")
        entry[:quiet] = true
        { status: "ok" }
      when "/readyz"
        allow(env, "GET", "HEAD")
        entry[:quiet] = true
        { status: "ok", rulebooks: @evaluators.size, evaluator_source: EVALUATOR_SOURCE }
      else raise Problem.new(404, "not_found", "No such path")
      end
    end

    def allow(env, *methods)
      return if methods.include?(env["REQUEST_METHOD"])

      raise Problem.new(405, "method_not_allowed", "Method not allowed", headers: { "allow" => methods.join(", ") })
    end

    def decide(env, entry)
      request = read(env)
      evaluator = @evaluators[request["rulebook"]]
      raise Problem.new(409, "unknown_rulebook", "This service does not hold that rulebook") if evaluator.nil?

      rulebook = evaluator.rulebook
      entry[:rulebook] = rulebook.id
      facts = Inputs.parse(request["facts"], class_codes: rulebook.classes.keys)
      answer = evaluator.decide(facts)
      entry.merge!(carrier: facts.carrier, outcome: answer[:outcome])
      { rulebook: rulebook.id, **answer, evaluator_source: EVALUATOR_SOURCE }
    rescue Inputs::Invalid => error
      raise Problem.new(422, "invalid_facts", "The facts are not valid", fields: error.problems)
    end

    def read(env)
      bytes = env["rack.input"]&.read(MAX_BYTES + 1).to_s
      raise Problem.new(413, "too_large", "The request is larger than #{MAX_BYTES} bytes") if bytes.bytesize > MAX_BYTES

      request = JSON.parse(bytes)
      unless request.is_a?(Hash) && request["rulebook"].is_a?(String)
        raise Problem.new(400, "bad_request", "The request needs a rulebook and facts")
      end

      request
    rescue JSON::ParserError
      raise Problem.new(400, "bad_json", "The request is not JSON")
    end

    def write(**entry)
      @log.write("#{JSON.generate({ time: Time.now.utc.strftime("%FT%T.%LZ"), **entry })}\n")
    end
  end
end
