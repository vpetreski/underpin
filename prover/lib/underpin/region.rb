module Underpin
  # A real applicant with two answers.
  Witness = Data.define(:facts, :old, :new)

  # Applicants whose answer changes from `old` to `new`: any combination of these values that meets the validity
  # constraint. `ranges` maps the level of a field to sorted positions; a field that does not matter is left out.
  class Region
    attr_reader :old, :new, :witness

    def initialize(schema, ranges, old, new, witness)
      @schema, @ranges, @old, @new, @witness = schema, ranges, old, new, witness
    end

    def cover?(facts)
      @ranges.all? do |level, ranges|
        field = @schema.fields[level]
        position = field.position(facts.fetch(field.name))
        ranges.any? { |from, to| position.between?(from, to) }
      end
    end

    def conditions = @ranges.sort.to_h { |level, ranges| [@schema.fields[level].name, @schema.fields[level].describe(ranges)] }

    def to_s
      who = conditions.map { |name, words| "#{name}: #{words}" }.join("; ")
      "#{who.empty? ? "everybody" : who} => #{Answer.describe(old)} becomes #{Answer.describe(new)}"
    end
  end
end
