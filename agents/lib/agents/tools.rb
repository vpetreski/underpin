# frozen_string_literal: true

require "digest"
require "yaml"

module Agents
  # What an agent can do. Each tool is one call of API v2 with a token that can do that and nothing more. There is no tool
  # that binds, and none that repeats what an applicant wrote.
  class Tools
    SCOPES = {
      "read_appetite" => %w[quotes:read],
      "create_application" => %w[applications:write],
      "change_application" => %w[applications:write],
      "ask_for_quotes" => %w[quotes:run],
      "read_quotes" => %w[quotes:read],
      "hand_over_bind" => %w[quotes:read]
    }.freeze

    OUTCOMES = "accept: wants it. refer: wants it, but a person at the carrier looks first. decline: does not want it. not_offered: does not sell this line there. " \
               "needs_answer: cannot say yet, because an answer is missing."
    ASK = "Under `missing` stand the open questions. Ask the person each of them, word for word if you like, and put the answers in with change_application. " \
          "Do not guess, do not estimate, do not enter 0. If the person does not know, leave the answer out and say which carriers stay undecided."
    STATUS = { "bindable" => "The person can bind it: hand_over_bind", "referred" => "An underwriter at the carrier decides. There is no price yet", "bound" => "Already bound",
               "withdrawn" => "The application changed after this quote. Ask for quotes again" }.freeze

    def initialize(monolith, web:, openapi:)
      @monolith = monolith
      @web = web.chomp("/")
      # The fields of an application are described once, in the monolith.
      @schemas = YAML.load_file(openapi).dig("components", "schemas")
    end

    def all = [read_appetite, create_application, change_application, ask_for_quotes, read_quotes, hand_over_bind]

    private

    def read_appetite
      tool "read_appetite", "What the six carriers think of an application, without asking them for a price. #{OUTCOMES} #{ASK}", { application_id: id("application") }, read_only_hint: true do |api, application_id:|
        appetite(api.get("applications/#{application_id}/appetite")["carriers"])
      end
    end

    def create_application
      tool "create_application", "Takes in an application. Give only answers that you have from the person or from a document they gave you, and leave the others out: " \
                                 "a missing answer is fine, an invented one is not. The same answers sent twice give the same application.",
           { answers: answers("NewApplication") }, idempotent_hint: true, destructive_hint: false do |api, answers:|
        made = api.post("applications", answers, once: true)
        { application_id: made["id"], next: "read_appetite says what the carriers think and which answers they still need." }
      end
    end

    def change_application
      tool "change_application", "Changes answers of an application. Name only the ones that change, each as the person gave it; null takes an answer back. " \
                                 "Quotes for the old answers are withdrawn.",
           { application_id: id("application"), answers: answers("ApplicationChange") }, idempotent_hint: true do |api, application_id:, answers:|
        api.patch("applications/#{application_id}", answers)
        { application_id:, changed: answers.keys, next: "Earlier quotes no longer count. Read the appetite and ask for quotes again." }
      end
    end

    def ask_for_quotes
      options = @schemas.fetch("QuoteRequest").fetch("properties")
      tool "ask_for_quotes", "Asks every carrier that wants this applicant for a price. It costs nothing and binds nobody. The prices come later: read_quotes. #{ASK}",
           { application_id: id("application"), **options.transform_keys(&:to_sym) }, required: %w[application_id], idempotent_hint: true, destructive_hint: false do |api, application_id:, **wanted|
        lines = api.post("applications/#{application_id}/quotes", wanted)["carriers"]
        { asked: lines.reject { |line| line["request"].start_with?("not_") }.map { |line| line["carrier"] }, **appetite(lines), next: "The carriers answer in their own time. Use read_quotes." }
      end
    end

    def read_quotes
      tool "read_quotes", "The quotes for an application as it is now. Money is whole dollars for a year. Show the person all of them; which one to take is theirs to decide.",
           { application_id: id("application") }, read_only_hint: true do |api, application_id:|
        { application_id:, quotes: api.get("applications/#{application_id}/quotes")["quotes"].map { |quote| offer(quote) } }
      end
    end

    def hand_over_bind
      tool "hand_over_bind", "Gives the address of the page on which the person can read this quote once more and bind it. This tool binds nothing, and neither can you. " \
                             "Use it when the person has chosen, and give them the address.",
           { quote_id: id("quote") }, read_only_hint: true do |api, quote_id:|
        quote = api.get("quotes/#{quote_id}")
        raise Failed.new("not_bindable", "#{STATUS.fetch(quote["status"])}.") unless quote["status"] == "bindable"

        { **offer(quote), bound: false, page: "#{@web}/quotes/#{quote_id}/confirmation", next: "Nothing is bound. The person opens the page, signed in, reads it and decides." }
      end
    end

    def appetite(lines)
      open = lines.select { |line| line["outcome"] == "needs_answer" }.group_by { |line| line["field"] }
      missing = open.map { |field, some| { field:, question: QUESTIONS.fetch(field.to_sym), asked_by: some.map { |line| line["carrier"] } } }
      { carriers: lines.map { |line| line.slice("carrier", "outcome", "reason") }, missing:, missing_means: missing.any? ? ASK : "No carrier needs another answer." }
    end

    def offer(quote)
      { quote_id: quote["id"], **quote.slice("carrier", "status", "premium", "cover_limit", "deductible", "effective_on", "expires_at").transform_keys(&:to_sym), status_means: STATUS.fetch(quote["status"]) }
    end

    def id(what) = { type: "integer", minimum: 1, description: "The number of the #{what}" }

    def answers(schema)
      schema = @schemas.fetch(schema)
      schema.merge("properties" => schema["properties"].to_h { |name, type| [name, QUESTIONS.key?(name.to_sym) ? type.merge("description" => QUESTIONS[name.to_sym]) : type] })
    end

    def tool(name, description, properties, required: properties.keys.map(&:to_s), **hints, &work)
      monolith = @monolith
      MCP::Tool.define(name:, description:, annotations: { open_world_hint: false, **hints }, input_schema: { type: "object", additionalProperties: false, properties:, required: }) do |server_context:, **arguments|
        MCP::Tool::Response.new(structured_content: work.call(Api.new(monolith, server_context.auth_info), **arguments))
      rescue Failed => e
        MCP::Tool::Response.new(structured_content: { refused: e.code, why: e.message, field: e.field }.compact, error: true)
      rescue Monolith::Silent
        MCP::Tool::Response.new(structured_content: { refused: "no_answer", why: "The system did not answer. Nobody knows whether this was done. Read before you do it again." }, error: true)
      end
    end

    # A "no" that the agent may read and act on.
    class Failed < StandardError
      attr_reader :code, :field

      def initialize(code, message, field = nil)
        @code = code
        @field = field
        super(message)
      end
    end

    # API v2 with the token of this one call.
    class Api
      def initialize(monolith, access)
        @monolith = monolith
        @access = access
      end

      def get(path) = answer(:Get, path)
      def patch(path, body) = answer(:Patch, path, body)

      # `once`: a call that is sent again after a lost answer finds what the lost one made. Within one session of the person.
      def post(path, body, once: false)
        once ? answer(:Post, path, body, key: Digest::SHA256.hexdigest(JSON.generate([@access.claims["sid"], path, body.sort_by { |name, _| name }]))) : answer(:Post, path, body)
      end

      private

      def answer(*, **)
        status, body = @monolith.call(@access.token, *, **)
        return body if status < 400

        raise Failed.new(body["code"].to_s, body["detail"].to_s, body["field"])
      end
    end
  end
end
