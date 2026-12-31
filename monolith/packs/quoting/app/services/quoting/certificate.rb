# frozen_string_literal: true

module Quoting
  # The proof, read again and hashed again each time somebody wants to move the switch.
  class Certificate
    HASHES = %i[prover schema legacy_source evaluator_source rulebook].freeze

    def self.read = new(Rails.configuration.x.proof)

    def initialize(config)
      @config = config
      @claims = JSON.parse(File.read(at(config[:certificate])), symbolize_names: true)
      @claims = {} unless @claims.is_a?(Hash)
    rescue SystemCallError, JSON::ParserError
      @claims = {}
    end

    def rulebook = @claims[:rulebook]
    def evaluator_source = @claims[:evaluator_source]

    # => what is wrong, [] when the proof holds. `running` is the hash the service gives for its own evaluator.
    def problems(running:)
      return [:certificate_missing] if @claims.empty?

      problems = @claims[:equal] == true ? [] : [:not_equal]
      found = { prover: hash_of(:prover), schema: hash_of(:schema), legacy_source: hash_of(:legacy_source),
                evaluator_source: running, rulebook: hash_of(:rulebook) }
      problems + HASHES.reject { |name| found[name] && found[name] == @claims[name] }.map { |name| :"#{name}_changed" }
    end

    private

    def at(path) = File.join(@config[:root], path)

    def hash_of(name)
      files = Array(@config[name]).flat_map { |pattern| Dir[at(pattern)] }.sort
      return if files.empty?

      files.each_with_object(Digest::SHA256.new) { |file, hash| hash << File.binread(file) }.hexdigest
    end
  end
end
