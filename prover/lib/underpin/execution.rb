module Underpin
  # One call of the traced method. `current` lets the guards of the isolated process know that a call is under way.
  class Execution
    class << self
      attr_accessor :current
    end

    attr_reader :schema, :answer

    def initialize(schema) = @schema = schema

    def call(method)
      @method = method
      Execution.current = self
      value = method.call(Facts.new(self))
      Execution.current = nil
      raise @refusal if @refusal
      @answer = Answer.plain(value, self)
      self
    rescue ::Exception => error
      # The refusal is kept: code that says `rescue Exception` can catch it, but cannot make it go away.
      raise @refusal if @refusal
      raise unless error.is_a?(StandardError)
      @answer = Raised.new(error.class.name)
      self
    ensure
      Execution.current = nil
    end

    def refuse(why, field: nil, operation: nil)
      # When the call is over, no frame of the traced code is left to name.
      @refusal ||= NotProvable.new(why, field:, operation:, line: Execution.current ? NotProvable.traced_line : NotProvable.line_of(@method))
      ::Kernel.raise @refusal
    end

    private

    def declared(name)
      schema[name] or refuse("the schema does not declare this field", field: name, operation: :read)
    end
  end
end
