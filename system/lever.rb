# frozen_string_literal: true

require "json"

# Moves the switch by the commands an operator has. Every answer is a Hash: { routes: [...] } or { refused:, message: }.
class Lever
  AGENCIES = %w[harbor summit].freeze
  CARRIERS = %w[larkmoor quillhaven dunmarrow fennimoor velloway tarnsey].freeze
  STATES = %w[legacy shadow canary service].freeze

  def initialize(repository = ENV.fetch("REPOSITORY", "/app"), env: {})
    @people = File.readlines(ENV.fetch("PEOPLE", "/tmp/people.jsonl")).map { |line| JSON.parse(line) }
    @console = IO.popen(env, ["bin/rails", "runner", File.expand_path("lever_console.rb", __dir__)], "r+", chdir: "#{repository}/monolith")
    answer
  end

  def status(agency) = ask(agency, "status").fetch(:routes)
  def forward(agency, carrier, from) = ask(agency, "forward", carrier, from)
  def back(agency, carrier, from) = ask(agency, "back", carrier, from)
  def rulebook(agency, carrier, from, to) = ask(agency, "rulebook", carrier, from, to)
  def close = @console.close

  private

  def ask(agency, command, *more)
    omar = @people.find { |person| person.values_at("agency", "role") == [agency, "operator"] } || raise("#{agency} has no operator")
    @console.puts(JSON.generate({ words: [command, agency, *more], operator: omar["email"], password: omar["password"] }))
    answer
  end

  def answer
    while (line = @console.gets)
      return JSON.parse(line.delete_prefix("=> "), symbolize_names: true) if line.start_with?("=> ")

      warn line
    end
    raise "the switch commands did not start"
  end
end
