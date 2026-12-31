module Underpin
  # The untouched method on one real applicant, with real integers.
  class Replay < Execution
    def initialize(schema, facts)
      super(schema)
      @facts = facts
    end

    def read(name)
      declared(name)
      @facts.fetch(name)
    end

    # A leaf claims one answer for everybody in it. Some things Ruby decides without asking a symbolic integer
    # (`5.eql?(x)`, `case x when Integer`), and then the claim is wrong. So the real method is asked at both ends
    # of every range and at every literal inside it. All fields move at once: any disagreement counts.
    def self.check(schema, leaf, literals, method)
      fields = leaf.box.keys.map { |level| schema.fields[level] }
      values = candidates(schema, leaf, literals)
      times = values.map(&:size).max || 1
      times.times do |turn|
        facts = schema.lowest.dup
        fields.each_with_index { |field, i| facts[field.name] = field.value(values[i][(turn + i) % values[i].size]) }
        real = new(schema, facts).call(method).answer
        next if real.eql?(leaf.answer)
        raise NotProvable.new("the trace says #{Answer.describe(leaf.answer)}, the real method says #{Answer.describe(real)} for " \
                              "#{facts.slice(*fields.map(&:name))}", operation: :replay, line: NotProvable.line_of(method))
      end
      times
    end

    def self.candidates(schema, leaf, literals)
      leaf.box.map do |level, (from, to)|
        next [from] if from == to
        first = literals.bsearch_index { |n| n > from } || literals.size
        last = literals.bsearch_index { |n| n >= to } || literals.size
        [from, to, *literals[first...last]]
      end
    end
    private_class_method :candidates
  end
end
