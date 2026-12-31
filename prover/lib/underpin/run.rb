module Underpin
  # A question the method asked, where the applicant may still go more than one way. `starts` are the
  # positions of the field where each way begins.
  Choice = Struct.new(:question, :starts, :taken)

  # One path through the traced method. It repeats the choices it is given and takes the first way at every new one.
  class Run < Execution
    attr_reader :path, :log, :box, :differences

    def initialize(schema, given, compare_fields: false)
      super(schema)
      @given, @compare_fields = given, compare_fields
      @path, @log, @box, @values, @differences, @order = [], [], {}, {}, [], {}
    end

    # Finite fields fork here and give a real Ruby value, so that `case`, `if`, Hash and Set are answered by Ruby
    # itself. Only a present integer stays symbolic.
    def read(name)
      field = declared(name)
      check_current(field, :read)
      @log << name
      @values.fetch(name) do
        way = choose(field.level, field.starts)
        @values[name] = field.finite? ? finite(field, way) : integer(field, way)
      end
    end

    def below?(field, bound)
      check_current(field, :compare)
      low, high = @box[field.level]
      yes = if high < bound then true
            elsif low >= bound then false
            else choose(field.level, [field.low, bound]).zero?
            end
      @box[field.level] = [low, bound - 1] if yes && bound <= high
      @box[field.level] = [bound, high] if !yes && bound > low
      @log << [field.name, bound, yes]
      yes
    end

    # left < right, for two fields. Only the validity constraint may ask this; an interval per field cannot hold it.
    def before?(left, right, operation)
      x, y = left.__field__, right.__field__
      if !@compare_fields || x == y
        refuse("a comparison of fields needs a declared derived field", field: "#{x.name}, #{y.name}", operation:)
      end
      check_current(x, operation)
      limit = right.__offset__(operation) - left.__offset__(operation) - 1
      yes = at_most?(x.level, y.level, limit)
      @log << [x.name, y.name, limit, yes]
      yes
    end

    private

    def finite(field, way)
      @box[field.level] = [field.starts[way]] * 2
      field.value(field.starts[way])
    end

    def integer(field, way)
      @box[field.level] = way.zero? ? field.present : [field.missing_at] * 2
      Symbolic.new(self, field) if way.zero?
    end

    # x - y <= limit. Asked the other way round it is the same question, so that it is stored one way only.
    def at_most?(x, y, limit)
      return !at_most?(y, x, -limit - 1) if x > y
      @order.fetch([x, y, limit]) do |question|
        yes = choose(question, [0, 1]).zero?
        @differences << (yes ? [x, y, limit] : [y, x, -limit - 1])
        @order[question] = yes
      end
    end

    def choose(question, starts)
      return 0 if starts.size == 1
      given = @given[@path.size]
      if given && (given.question != question || given.starts != starts)
        refuse("the method asked something else than on the run before: it depends on something hidden", operation: :repeat)
      end
      @path << (given || Choice.new(question, starts, 0))
      @path.last.taken
    end

    # A value that was kept from an earlier run (`@limit ||= facts.revenue`) belongs to another applicant.
    def check_current(field, operation)
      return if Execution.current.equal?(self)
      Execution.current&.refuse("a value from an earlier run was used", field: field.name, operation:)
      refuse("a value was used after its run", field: field.name, operation:)
    end
  end
end
