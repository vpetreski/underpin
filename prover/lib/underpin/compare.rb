module Underpin
  # Compares two diagrams for every applicant that meets the validity constraint.
  class Compare
    # `regions` holds the changes of outcome or of the field asked for. `reason_changes` holds those where only
    # the text of the reason differs; they are for reading and do not make the two sides different.
    class Result
      attr_reader :regions, :reason_changes, :witness

      def initialize(regions, reason_changes, witness)
        @regions, @reason_changes, @witness = regions, reason_changes, witness
      end

      # Without an argument this is the verdict; with one it stays Ruby's own question about identity.
      def equal?(*other) = other.empty? ? regions.empty? : super

      def to_s = equal? ? "equal for every valid applicant" : regions.join("\n")
    end

    def self.call(before, after) = new(before, after).result

    def initialize(before, after)
      raise ArgumentError, "both sides must be traced over the same schema object" unless before.schema.equal?(after.schema)
      @old, @new, @schema = before, after, before.schema
      @nodes, @known, @found = Nodes.new(@schema.fields.size), {}, []
    end

    def result
      collect(difference(@old.root, @new.root), {})
      reasons, blocking = @found.partition { |r| Answer.deciding(r.old).eql?(Answer.deciding(r.new)) }
      Result.new(blocking, reasons, confirm(smallest(blocking)))
    end

    private

    # A diagram whose ends are nil where both sides agree, and [old answer, new answer] where they do not.
    def difference(old, new)
      return @nodes.end_with(nil) if old.equal?(new)
      return @nodes.end_with([old.value, new.value]) if old.end? && new.end?
      @known[[old.id, new.id]] ||= @nodes.split([old.level, new.level].min, [old, new]) { |a, b| difference(a, b) }
    end

    def collect(node, ranges)
      return collect_end(node.value, ranges) if node.end?
      field = @schema.fields[node.level]
      stops = [*node.starts.drop(1).map { |s| s - 1 }, field.high]
      node.starts.zip(stops, node.children).group_by { |_, _, child| child.id }.each_value do |parts|
        collect(parts[0][2], ranges.merge(node.level => parts.map { |from, to, _| [from, to] }))
      end
    end

    # A difference that no valid applicant can reach is none.
    def collect_end(change, ranges)
      return unless change
      point = @schema.constraint.smallest(ranges) or return
      @found << Region.new(@schema, ranges, *change, Witness.new(@schema.facts_at(point), *change))
    end

    def smallest(regions)
      regions.map(&:witness).min_by { |w| @schema.fields.map { |f| f.position(w.facts[f.name]) } }
    end

    # The proof rests on the trace, so its counterexample is shown to both real methods before anybody else sees it.
    def confirm(witness)
      return unless witness
      real = [@old, @new].map { |d| d.tree.decide(witness.facts) }
      return witness if real == [witness.old, witness.new] && @schema.valid?(witness.facts)
      raise NotProvable.new("the real methods do not confirm the witness #{witness.facts}", operation: :replay)
    end
  end
end
