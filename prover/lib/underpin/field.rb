module Underpin
  # A declared field. Its values are numbered by position, so that a state, a boolean and an amount of money
  # look alike to the diagram: positions low..high, in order. "Missing" is the last position, so that a witness
  # only shows a missing value when the missing value matters.
  class Field
    attr_reader :name, :level, :low, :high, :missing_at

    def self.finite(name, level, values, missing:)
      new(name, level, 0, values.size - 1, missing, values)
    end

    def self.integer(name, level, range, missing:)
      new(name, level, range.begin, range.end, missing, nil)
    end

    def initialize(name, level, low, last, missing, values)
      @name, @level, @low, @last, @values = name, level, low, last, values
      @missing_at = last + 1 if missing
      @high = @missing_at || last
      @starts = (low..@high).to_a.freeze if values
    end

    def finite? = !@values.nil?

    # Where the domain splits when the field is read: at every value, or only into present and missing.
    def starts = @starts || (@missing_at ? [@low, @missing_at] : [@low])

    def present = [@low, @last]
    def whole = [@low, @high]

    def value(position)
      return nil if position == @missing_at
      finite? ? @values.fetch(position) : position
    end

    def position(value)
      found = if value.nil? then @missing_at
              elsif finite? then @values.index { |v| v.eql?(value) }
              elsif value.is_a?(Integer) && value.between?(@low, @last) then value
              end
      found or raise ArgumentError, "#{value.inspect} is not a value of #{@name}"
    end

    def to_s
      kind = finite? ? "one of #{@values.map(&:inspect).join(" ")}" : "#{@low}..#{@last}"
      "#{@name}: #{kind}#{" or missing" if @missing_at}"
    end

    # Words for a set of positions, given as sorted [from, to] pairs.
    def describe(ranges) = finite? ? describe_values(ranges) : ranges.map { |r| describe_range(*r) }.join(" or ")

    private

    def describe_values(ranges)
      inside, outside = @starts.partition { |p| ranges.any? { |from, to| p.between?(from, to) } }
      return "anything but #{names(outside)}" if inside.size > 3 && outside.size < inside.size
      names(inside)
    end

    def names(positions) = positions.map { |p| (v = value(p)).nil? ? "missing" : v.is_a?(Array) ? v.join("/") : v.to_s }.join(", ")

    def describe_range(from, to)
      return "missing" if from == @missing_at
      return "#{describe_range(from, @last)} or missing" if to == @missing_at
      return digits(from) if from == to
      return "any number" if from == @low && to == @last
      return "up to #{digits(to)}" if from == @low
      return "#{digits(from)} or more" if to == @last
      "#{digits(from)} to #{digits(to)}"
    end

    # Years stay 1998; money gets its commas.
    def digits(number) = number.abs < 10_000 ? number.to_s : number.to_s.gsub(/(?<=\d)(?=(\d{3})+\z)/, ",")
  end
end
