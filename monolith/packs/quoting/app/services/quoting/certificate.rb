# frozen_string_literal: true

module Quoting
  # The proof, read again and hashed again each time somebody wants to move the switch.
  class Certificate
    HASHES = %i[prover schema legacy_source evaluator_source rulebook].freeze

    class << self
      # The legacy code against the service.
      def of_the_move = new(Rails.configuration.x.proof[:certificate])

      # One rulebook against the next. `before` names the one it was compared with.
      def of_change(rulebook) = rulebook.to_s.match?(/\A\h{64}\z/) ? new(File.join(Rails.configuration.x.proof[:changes], "#{rulebook}.json")) : new(nil)

      # Whether what a route is pinned to is still proved here. The service is not asked: an answer from another evaluator
      # than the pinned one is refused anyway.
      def holds_for?(rulebook, evaluator_source)
        first = rulebook == Rulebook.legacy_id
        certificate = first ? of_the_move : of_change(rulebook)
        certificate.rulebook == rulebook && (certificate.equal? || !first) && certificate.problems(running: evaluator_source).empty?
      end
    end

    def initialize(path)
      @config = Rails.configuration.x.proof
      claims = path && JSON.parse(File.read(at(path)), symbolize_names: true)
      @claims = claims.is_a?(Hash) ? claims : {}
    rescue SystemCallError, JSON::ParserError
      @claims = {}
    end

    %i[rulebook evaluator_source before summary regions].each { |name| define_method(name) { @claims[name] } }
    def missing? = @claims.empty?
    def equal? = @claims[:equal] == true

    # Names this change and no other: from where, to where, for whom it changes something, and the words in which that
    # was shown to the person who signs.
    def changes_digest = Digest::SHA256.hexdigest(JSON.generate([before, rulebook, summary, regions]))

    # => what is wrong, [] when every byte is the one that was proved. `running` is the hash the service gives for its
    # own evaluator. Whether equal or not is a question of its own.
    def problems(running:)
      return [:certificate_missing] if missing?

      found = { prover: hash_of(:prover), schema: hash_of(:schema), legacy_source: hash_of(:legacy_source), evaluator_source: running,
                rulebook: Rulebook.here?(rulebook) ? rulebook : nil }
      HASHES.reject { |name| found[name] && found[name] == @claims[name] }.map { |name| :"#{name}_changed" }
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
