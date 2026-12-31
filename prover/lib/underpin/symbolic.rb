module Underpin
  # Stands for the integer of one field, or for what adding, multiplying and dividing made of it. Every
  # comparison is turned into one question about the field itself, "is it below this bound?", and gets a real
  # true or false. It descends from BasicObject, so whatever is not defined here ends in method_missing and refuses.
  class Symbolic < BasicObject
    # Taken before the isolated process guards Module#===, and used wherever a value may be symbolic.
    KIND_OF = ::Module.instance_method(:===)

    def self.symbolic?(value) = KIND_OF.bind_call(self, value)

    def initialize(run, field, steps = [])
      @run, @field, @steps = run, field, steps
    end

    def __run__ = @run
    def __field__ = @field

    def <(other) = __below__(other, :<)
    def >=(other) = !__below__(other, :>=)
    def >(other) = __above__(other, :>)
    def <=(other) = !__above__(other, :<=)
    def ==(other) = __number__?(other, :==) && !__below__(other, :==) && !__above__(other, :==)
    def !=(other) = !(self == other)
    def ===(other) = self == other

    def <=>(other)
      return -1 if __below__(other, :<=>)
      __above__(other, :<=>) ? 1 : 0
    end

    def between?(low, high) = self >= low && self <= high

    def +(other) = __step__(:+, __constant__(other, :+))
    def -(other) = __step__(:+, -__constant__(other, :-))
    def *(other) = __step__(:*, __positive__(other, :*))
    def /(other) = __step__(:/, __positive__(other, :/))
    def to_i = self

    # Presence was decided when the field was read.
    def nil? = false

    # Integer asks for this when the constant stands on the left: `5 < x`, `(1..5).cover?(x)`.
    def coerce(other) = [Constant.new(__constant__(other, :coerce)), self]

    def respond_to?(name, _private = false)
      name == :coerce || __refuse__("respond_to?(#{name.inspect})")
    end

    # Methods that BasicObject brings along, and the three that Ruby's own collections call on a key.
    %i[! equal? eql? hash instance_eval instance_exec].each do |name|
      define_method(name) { |*, &_| __refuse__(name) }
    end

    def method_missing(name, *, **, &_) = __refuse__(name)

    def __refuse__(operation, why = "only comparisons, ranges, to_i, + and - with a constant, and * and / by a positive constant are supported")
      @run.refuse(why, field: @field.name, operation:)
    end

    # x + c, when that is all that was done to the field. The validity constraint compares two of these.
    def __offset__(operation)
      return @steps.sum { |_, k| k } if @steps.all? { |step, _| step == :+ }
      __refuse__(operation, "two fields can only be compared after + or - with a constant")
    end

    private

    def __below__(other, operation)
      return @run.before?(self, other, operation) if Symbolic.symbolic?(other)
      @run.below?(@field, __bound__(__constant__(other, operation)))
    end

    def __above__(other, operation)
      return @run.before?(other, self, operation) if Symbolic.symbolic?(other)
      !@run.below?(@field, __bound__(__constant__(other, operation) + 1))
    end

    # The steps never decrease, so "result < limit" is the same as "field < bound" for exactly one bound.
    def __bound__(limit)
      @steps.reverse_each do |step, k|
        limit = case step
                when :+ then limit - k
                when :* then -(-limit).div(k)
                when :/ then limit * k
                end
      end
      limit
    end

    def __step__(step, constant) = Symbolic.new(@run, @field, @steps + [[step, constant]])

    # No integer equals nil, a symbol or a string: Ruby says false, and so may we.
    def __number__?(other, operation)
      return true if Symbolic.symbolic?(other) || ::Integer === other
      case other
      when nil, true, false, ::Symbol, ::String then false
      else __refuse__(operation, "the other side is not an integer")
      end
    end

    def __constant__(other, operation)
      return other if !Symbolic.symbolic?(other) && ::Integer === other
      __refuse__(operation, "the other side is not an integer constant")
    end

    def __positive__(other, operation)
      return other if __constant__(other, operation) > 0
      __refuse__(operation, "the constant is not positive")
    end
  end

  # A constant that stands on the left of a symbolic integer. It turns the comparison round.
  class Constant < BasicObject
    def initialize(number) = @number = number

    def <(field) = field > @number
    def >(field) = field < @number
    def <=(field) = field >= @number
    def >=(field) = field <= @number
    def ==(field) = field == @number
    def +(field) = field + @number
    def *(field) = field * @number

    def <=>(field)
      return -1 if field > @number
      field < @number ? 1 : 0
    end

    def method_missing(name, field = nil, *)
      return field.__refuse__(name, "a constant on the left only works with comparisons, + and *") if Symbolic.symbolic?(field)
      ::Kernel.raise NotProvable.new("a lifted constant was used alone", operation: name)
    end
  end
end
