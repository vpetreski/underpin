module Underpin
  Fork = Struct.new(:question, :starts, :children)
  # `box` maps the level of a field that was read to its positions [from, to].
  Leaf = Struct.new(:box, :answer, :differences)

  # Runs the method again and again until every way at every choice was taken once.
  class Explorer
    attr_reader :leaves

    def initialize(schema, budget, method, compare_fields: false)
      @schema, @budget, @method, @compare_fields = schema, budget, method, compare_fields
      @leaves = []
    end

    def grow(given = [])
      run = run_twice(given)
      node = Leaf.new(run.box, run.answer, run.differences)
      @leaves << node
      (run.path.size - 1).downto(given.size) do |i|
        choice, before = run.path[i], run.path.first(i)
        others = (1...choice.starts.size).map { |way| grow([*before, Choice.new(choice.question, choice.starts, way)]) }
        node = Fork.new(choice.question, choice.starts, [node, *others])
      end
      node
    end

    private

    def run_twice(given)
      if @leaves.size >= @budget
        raise NotProvable.new("more than #{@budget} paths", operation: "path budget", line: NotProvable.line_of(@method))
      end
      one = run(given)
      two = run(one.path)
      return one if one.log == two.log && one.answer.eql?(two.answer)
      raise NotProvable.new("the same path ran twice and differed: the method depends on something hidden",
                            operation: :repeat, line: NotProvable.line_of(@method))
    end

    def run(given) = Run.new(@schema, given, compare_fields: @compare_fields).call(@method)
  end
end
