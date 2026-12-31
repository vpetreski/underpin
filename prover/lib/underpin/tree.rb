module Underpin
  # The whole decision tree of a method: each leaf is a box of applicants and the answer all of them get.
  class Tree
    attr_reader :schema, :root, :leaves, :method, :literals, :sources, :replays

    def initialize(schema:, root:, leaves:, method:, literals: [], sources: [], replays: 0)
      @schema, @root, @leaves, @method = schema, root, leaves, method
      @literals, @sources, @replays = literals, sources, replays
    end

    def size = leaves.size

    # The answer of the untouched method for one real applicant.
    def decide(facts) = Replay.new(schema, facts).call(method).answer

    def to_s
      leaves.map do |leaf|
        path = leaf.box.sort.map { |level, range| "#{schema.fields[level].name} #{schema.fields[level].describe([range])}" }
        "#{path.empty? ? "always" : path.join("; ")}: #{Answer.describe(leaf.answer)}"
      end.join("\n")
    end
  end
end
