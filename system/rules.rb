# frozen_string_literal: true

require "digest"

REPOSITORY = ENV.fetch("REPOSITORY", File.expand_path("..", __dir__))
require "#{REPOSITORY}/monolith/packs/appetite/app/public/appetite/facts"
require "#{REPOSITORY}/monolith/packs/appetite/app/public/appetite/legacy"
require "#{REPOSITORY}/appetite/lib/appetite/evaluator"

# What the answer has to be, worked out here and not by the server: by the legacy method for the first rulebook, and for
# a later one by the evaluator with that rulebook.
module Rules
  BOOKS = Dir["#{REPOSITORY}/appetite/rulebooks/v*.json"].sort.map { |file| Appetite::Rulebook.parse(File.binread(file)) }.freeze
  FIRST, SECOND = BOOKS.map(&:id)
  EVALUATORS = BOOKS.drop(1).to_h { |book| [book.id, Appetite::Evaluator.new(book)] }.freeze
  WORDS = %i[carrier line state kind].freeze
  DAYS = %i[quoted_on effective_on founded_on owned_since systems_updated_on].freeze
  CARRIERS = Appetite::Fields::CARRIERS.map(&:to_s).freeze

  module_function

  # => [outcome, field] as text, for an applicant as JSON writes it
  def answer(rulebook, applicant)
    facts = Appetite::Facts.derive(applicant.to_h { |name, value| [name.to_sym, cast(name.to_sym, value)] })
    found = rulebook == FIRST ? Appetite::Legacy.decide(facts) : EVALUATORS.fetch(rulebook).decide(facts)
    found.values_at(:outcome, :field).map { |word| word&.to_s }
  end

  def cast(name, value)
    return value.to_sym if WORDS.include?(name) && value
    return Date.iso8601(value) if DAYS.include?(name) && value.is_a?(String)

    value
  end
end
