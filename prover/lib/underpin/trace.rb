module Underpin
  module Trace
    # `literals` are integers to replay besides the ends of every range, for example those of a rulebook that is
    # data. Outside the browser the literals of every source file that ran are added; `sources` names further
    # files, such as one that only holds constants.
    def self.run(schema, budget: 200_000, literals: [], sources: [], &method)
      raise ArgumentError, "a block that calls the method is needed" unless method
      explorer = Explorer.new(schema, budget, method)
      root = explorer.grow
      leaves = explorer.leaves
      ran = Sources.ran { leaves.each { |leaf| Replay.check(schema, leaf, [], method) } } if defined?(Sources)
      sources = [*ran, *sources].uniq.sort
      literals = [*literals, *(Sources.integers(sources) if defined?(Sources))].uniq.sort
      replays = leaves.sum { |leaf| Replay.check(schema, leaf, literals, method) }
      Tree.new(schema:, root:, leaves:, method:, literals:, sources:, replays:)
    end
  end
end
