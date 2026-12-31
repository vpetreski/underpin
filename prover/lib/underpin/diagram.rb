module Underpin
  # The tree in its one normal form: fields in the order of the schema, each asked at most once on a way down.
  # Same root, same answers; different roots, some applicant with different answers.
  class Diagram
    attr_reader :schema, :root, :tree

    def self.from(tree) = new(tree)

    def initialize(tree)
      @tree, @schema, @nodes = tree, tree.schema, tree.schema.nodes
      @known = {}
      @root = convert(tree.root)
      @known = nil
    end

    def decide(facts)
      node = root
      node = node.child_at(position(node.level, facts)) until node.end?
      node.value
    end

    def size
      seen, waiting = {}.compare_by_identity, [root]
      while (node = waiting.pop)
        next if seen[node]
        seen[node] = true
        waiting.concat(node.children) unless node.end?
      end
      seen.size
    end

    private

    def position(level, facts) = schema.fields[level].position(facts.fetch(schema.fields[level].name))

    def convert(branch)
      return @nodes.end_with(branch.answer) if branch.is_a?(Leaf)
      ask(branch.question, branch.starts, branch.children.map { |c| convert(c) })
    end

    # The diagram that looks at one field and goes on with the child for that part of its domain. The children may
    # ask for earlier fields, which then have to move above, or for this field again, which is then cut to the part.
    def ask(level, starts, children)
      return children[0] if children.all? { |c| c.equal?(children[0]) }
      @known[[level, starts, children.map(&:id)]] ||=
        if (first = children.map(&:level).min) < level
          @nodes.split(first, children) { |parts| ask(level, starts, parts) }
        else
          parts = starts.each_index.flat_map { |i| cut(children[i], level, starts[i], starts[i + 1]) }
          @nodes.node(level, parts.map(&:first), parts.map(&:last))
        end
    end

    def cut(child, level, from, stop)
      return [[from, child]] unless child.level == level
      inside = child.starts.select { |s| s > from && (stop.nil? || s < stop) }
      [from, *inside].map { |s| [s, child.child_at(s)] }
    end
  end
end
