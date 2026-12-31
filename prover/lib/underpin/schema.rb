module Underpin
  # The applicants a proof speaks about: every field with all its values, and what is always true between them.
  class Schema
    NAME = /\A[a-z_][a-z0-9_]*\z/

    def self.define(&) = new.tap { |schema| schema.send(:build, &) }

    attr_reader :fields, :constraint, :nodes, :lowest

    def [](name) = @by_name[name]
    def facts_at(point) = fields.to_h { |f| [f.name, f.value(point[f.level])] }
    def to_s = fields.join("\n")

    # Also called again in the isolated process, where nothing in the block can go unnoticed.
    def trace_constraint = Constraint.from(self, @valid)

    def valid?(facts)
      @valid.nil? || Replay.new(self, facts).call(@valid).answer == true
    end

    private

    def build(&)
      @fields, @by_name = [], {}
      instance_exec(&)
      raise ArgumentError, "a schema needs a field" if @fields.empty?
      @fields.freeze
      @lowest = facts_at(@fields.map(&:low)).freeze
      @nodes = Nodes.new(@fields.size)
      @constraint = trace_constraint
      raise ArgumentError, "no applicant can meet the validity constraint" if @constraint.empty?
    end

    def enum(name, values, missing: false)
      values = values.map { |v| enum_value(name, v) }
      raise ArgumentError, "#{name} needs values, each only once" if values.empty? || values.uniq.size != values.size
      add(name) { |level| Field.finite(name, level, values, missing:) }
    end

    def boolean(name, missing: false) = add(name) { |level| Field.finite(name, level, [false, true], missing:) }

    def integer(name, range, missing: false)
      unless range.begin.is_a?(Integer) && range.end.is_a?(Integer) && !range.exclude_end? && range.begin <= range.end
        raise ArgumentError, "#{name} needs a range of integers with both ends"
      end
      add(name) { |level| Field.integer(name, level, range, missing:) }
    end

    def valid(&block)
      raise ArgumentError, "a schema has one validity constraint" if @valid
      @valid = block or raise ArgumentError, "valid needs a block"
    end

    def add(name)
      raise ArgumentError, "#{name.inspect} is not a field name" unless name.is_a?(Symbol) && NAME.match?(name) && name != :fetch
      raise ArgumentError, "#{name} is declared twice" if @by_name[name]
      @fields << (@by_name[name] = yield(@fields.size))
    end

    # The traced code gets these very objects, so it must not be able to change them.
    def enum_value(name, value)
      case value
      when Symbol, Integer, true, false then value
      when String then value.dup.freeze
      when Array then value.map { |v| enum_value(name, v) }.freeze
      else raise ArgumentError, "#{name} cannot have the value #{value.inspect}; use missing: true for nil"
      end
    end
  end
end
