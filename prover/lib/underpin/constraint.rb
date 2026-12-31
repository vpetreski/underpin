module Underpin
  # What is always true of a real applicant. The block is traced like any method, but it may also compare two
  # fields. What is left is a list of cases: a range for each field and differences "x - y is at most d".
  class Constraint
    Case = Struct.new(:ranges, :differences)

    def self.from(schema, block, budget: 200_000)
      return new(schema, [Case.new({}, [])]) unless block
      explorer = Explorer.new(schema, budget, block, compare_fields: true)
      explorer.grow
      new(schema, explorer.leaves.select { |leaf| holds?(leaf, schema, block) }.map { |leaf| Case.new(leaf.box, leaf.differences) })
    end

    # Some leaves contradict themselves (a <= b, b <= c, c < a) and hold nobody. The others are run once for real.
    def self.holds?(leaf, schema, block)
      point = new(schema, []).solve(Case.new(leaf.box, leaf.differences), {}, schema.fields.size + 1)
      return false unless point
      real = Replay.new(schema, schema.facts_at(point)).call(block).answer
      return real == true if real.eql?(leaf.answer) && [true, false].include?(real)
      raise NotProvable.new("the validity constraint must answer true or false, and the same for real values", operation: :valid)
    end

    def initialize(schema, cases)
      @schema, @cases = schema, cases
    end

    def empty? = @cases.empty?

    # The smallest valid applicant inside these positions, as one position per field, or nil. The fields are
    # compared in the order of the schema.
    def smallest(ranges) = @cases.filter_map { |c| solve(c, ranges) }.min

    # Every field starts at its lowest allowed position and only moves up when a difference forces it. What comes
    # out is therefore the lowest solution in every field at once. `rounds` stops a contradiction from climbing for ever.
    def solve(one, ranges, rounds = nil)
      allowed = @schema.fields.map { |f| clip(ranges[f.level] || [f.whole], one.ranges[f.level]) }
      point = allowed.map { |r| r.empty? ? (return nil) : r[0][0] }
      loop do
        moved = false
        one.differences.each do |x, y, limit|
          next if point[y] >= point[x] - limit
          point[y] = first_from(allowed[y], point[x] - limit) or return nil
          moved = true
        end
        return point unless moved
        return nil if rounds && (rounds -= 1).negative?
      end
    end

    private

    def clip(ranges, limits)
      return ranges unless limits
      from, to = limits
      ranges.filter_map { |a, b| [a > from ? a : from, b < to ? b : to] if a <= to && b >= from }
    end

    def first_from(ranges, position)
      ranges.each { |from, to| return from > position ? from : position if to >= position }
      nil
    end
  end
end
