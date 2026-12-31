# frozen_string_literal: true

require "date"
require "digest"
require "json"
require_relative "inputs"

# Everything between a request and an answer is in this file and in inputs.rb, so one hash over both names it.
module Appetite
  EVALUATOR_FILES = %w[evaluator.rb inputs.rb].map { |name| File.join(__dir__, name) }.freeze
  EVALUATOR_SOURCE = EVALUATOR_FILES.each_with_object(Digest::SHA256.new) { |file, hash| hash << File.binread(file) }.hexdigest

  # The rules of all carriers at one version. Its id is the SHA-256 of its bytes, so the bytes must be the one
  # canonical way to write it: keys sorted, no spaces, whole numbers and ASCII only.
  class Rulebook
    class Invalid < StandardError; end

    Rule = Data.define(:conditions, :answer)
    Condition = Data.define(:field, :operator, :value)

    OUTCOMES = %w[accept refer decline not_offered needs_answer].freeze
    COMPARISONS = %w[above at_least below at_most].freeze

    attr_reader :id, :version, :classes

    def self.canonical(value)
      case value
      when Hash then "{#{value.sort.map { |key, item| "#{JSON.generate(key)}:#{canonical(item)}" }.join(",")}}"
      when Array then "[#{value.map { |item| canonical(item) }.join(",")}]"
      when String
        raise Invalid, "text is not ASCII" unless value.ascii_only?

        JSON.generate(value)
      when Integer, true, false, nil then JSON.generate(value)
      else raise Invalid, "a #{value.class} has no canonical form"
      end
    end

    def self.parse(bytes)
      document = JSON.parse(bytes)
      raise Invalid, "the bytes are not canonical" unless canonical(document) == bytes

      new(document, id: Digest::SHA256.hexdigest(bytes))
    end

    def initialize(document, id:)
      @id = id
      @version = document.fetch("version")
      @classes = document.fetch("classes")
      @rules = document.fetch("carriers").to_h { |name, rules| [name.to_sym, compile(name, rules)] }
      freeze
    end

    def rules_for(carrier) = @rules.fetch(carrier)

    private

    def compile(carrier, rules)
      compiled = rules.map do |rule|
        Rule.new(conditions: rule.fetch("when").map { |given| condition(given) }, answer: answer(rule.fetch("then")))
      end
      raise Invalid, "#{carrier} can end without an answer" unless compiled.last&.conditions&.empty?

      compiled.freeze
    end

    def condition(given)
      field = given.fetch("field")
      operator, value = given.except("field").first
      raise Invalid, "a condition on #{field} is not one comparison" unless given.size == 2
      raise Invalid, "#{operator} does not fit #{field}" unless fits?(field, operator, value)

      value = value.map(&:to_sym) if operator.end_with?("in") && Inputs::NAMES.key?(field.to_sym)
      value = Date.iso8601(value).jd if operator == "before"
      Condition.new(field: field.to_sym, operator: operator.to_sym, value: value.freeze)
    end

    def fits?(field, operator, value)
      name = field.to_sym
      case operator
      when "in", "not_in"
        allowed = field == "class" ? @classes.values.flatten : Inputs::NAMES.fetch(name, [])
        value.is_a?(Array) && value.any? && (value - allowed).empty?
      when "missing" then value == true && Inputs.members.include?(name) && !Inputs::REQUIRED.include?(name)
      when "is" then Inputs::BOOLEANS.include?(name) && [true, false].include?(value)
      when "before" then %i[quoted_on effective_on].include?(name) && value.is_a?(String)
      when *COMPARISONS then Inputs::NUMBERS.key?(name) && value.is_a?(Integer)
      else false
      end
    end

    def answer(given)
      outcome, field, reason = given.fetch_values("outcome", "field", "reason")
      raise Invalid, "#{outcome} is not an outcome" unless OUTCOMES.include?(outcome)
      raise Invalid, "#{outcome} and its field do not fit" unless (outcome == "needs_answer") == !field.nil?

      { outcome: outcome.to_sym, field: field&.to_sym, reason: reason.to_sym }.freeze
    end
  end

  # Reads a carrier's rules from top to bottom; the first one that fits is the answer.
  class Evaluator
    ASK_FOR_CLASS = { outcome: :needs_answer, field: :class_code, reason: :class_split }.freeze

    attr_reader :rulebook

    def initialize(rulebook)
      @rulebook = rulebook
    end

    def decide(facts)
      @rulebook.rules_for(facts.carrier).each do |rule|
        fits = rule.conditions.all? do |condition|
          result = holds(condition, facts)
          return ASK_FOR_CLASS if result == :unclear

          result
        end
        return rule.answer if fits
      end
      raise "no rule fits" # Rulebook refuses a carrier whose last rule has a condition
    end

    private

    # A missing value fits no comparison. The rules ask for it first, where it matters.
    def holds(condition, facts)
      return class_holds(condition, facts) if condition.field == :class

      value = facts[condition.field]
      return value.nil? if condition.operator == :missing
      return false if value.nil?

      limit = condition.value
      case condition.operator
      when :in then limit.include?(value)
      when :not_in then !limit.include?(value)
      when :is then value == limit
      when :above then value > limit
      when :at_least then value >= limit
      when :below, :before then value < limit
      when :at_most then value <= limit
      end
    end

    # An old class code can stand for several of today's. If they do not all lead the same way, only the
    # applicant can say which one it is.
    def class_holds(condition, facts)
      codes = @rulebook.classes.fetch(facts.class_code)
      inside = codes.count { |code| condition.value.include?(code) }
      return :unclear unless inside == 0 || inside == codes.size

      condition.operator == :in ? inside > 0 : inside == 0
    end
  end
end
