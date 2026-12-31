module Underpin
  # Makes the nodes of diagrams and never makes the same one twice. With one variable per field, a fixed order of
  # fields and equal neighbours merged, two diagrams from one table answer alike exactly when they are the same object.
  class Nodes
    # A node covers the whole domain of its field: child i holds from starts[i] up to the next start.
    Node = Struct.new(:id, :level, :starts, :children) do
      def end? = false
      def child_at(position) = children[(starts.bsearch_index { |s| s > position } || starts.size) - 1]
    end

    End = Struct.new(:id, :level, :value) do
      def end? = true
    end

    def initialize(end_level)
      @end_level = end_level
      @nodes, @ends = {}, {}
    end

    def size = @nodes.size + @ends.size
    def end_with(value) = @ends[value] ||= End.new(size, @end_level, value)

    def node(level, starts, children)
      kept = children.each_index.select { |i| i.zero? || !children[i].equal?(children[i - 1]) }
      return children[0] if kept.size == 1
      starts, children = starts.values_at(*kept), children.values_at(*kept)
      @nodes[[level, starts, children.map(&:id)]] ||= Node.new(size, level, starts, children)
    end

    # Splits the first field that any of these diagrams asks for, wherever one of them splits it, and hands the
    # parts to the block.
    def split(level, diagrams)
      splitting = diagrams.select { |d| d.level == level }
      starts = splitting.flat_map(&:starts).uniq.sort
      node(level, starts, starts.map { |s| yield(diagrams.map { |d| d.level == level ? d.child_at(s) : d }) })
    end
  end
end
