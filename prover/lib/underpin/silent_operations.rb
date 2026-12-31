module Underpin
  # Questions that Ruby answers about a symbolic integer without calling any method of it, so that it cannot
  # refuse by itself: `5.eql?(x)`, `[1, 5] & [x]`, `case x when Integer`. Without these guards only the replay
  # finds them, and only when the number that matters is written in the source.
  module SilentOperations
    # The methods of an integer that do ask the other side.
    ASKING = %i[== === < <= > >= <=> + - * / between? clamp].freeze
    BY_HASH_KEY = %i[& | - difference union intersection intersect? eql?].freeze
    LOOKUPS = %i[[] key? has_key? include? member? === fetch dig values_at delete].freeze

    module_function

    def guard
      # eql? comes from Numeric and equal? from BasicObject, so the list is not only what Integer defines itself.
      refuse(Integer, (Integer.instance_methods - Object.instance_methods | %i[eql? equal?]) - ASKING)
      refuse(Module, %i[===])
      refuse(Array, BY_HASH_KEY)
      [Hash, Struct, Data, Range].each { |owner| refuse(owner, %i[eql?]) }
      # These turn the integer away with a TypeError, or keep it for later, instead of asking it.
      [Float, Rational, Complex].each { |owner| refuse(owner, %i[step coerce floor ceil round truncate] & owner.instance_methods) }
      refuse(Range, %i[step %])
      refuse(String, %i[append_as_bytes])
      # A lookup by value calls `hash` on the key, and that refuses. By identity it asks nothing.
      [Hash, Set].each { |owner| refuse(owner, LOOKUPS & owner.instance_methods) { |receiver| receiver.compare_by_identity? } }
    end

    def refuse(owner, names, &only_if)
      guard = Module.new do
        names.each do |name|
          define_method(name) do |*arguments, **options, &block|
            if Execution.current && (only_if.nil? || only_if.call(self)) && (found = SilentOperations.symbolic_in([self, arguments]))
              found.__refuse__("#{owner}##{name}", "Ruby would answer this without asking the field")
            end
            super(*arguments, **options, &block)
          end
        end
      end
      owner.prepend(guard)
    end

    # Walks by index and with the unguarded test, because it runs inside the guards.
    def symbolic_in(value)
      return value if Symbolic.symbolic?(value)
      parts = parts_of(value) or return
      i = 0
      while i < parts.size
        found = symbolic_in(parts[i])
        return found if Symbolic.symbolic?(found)
        i += 1
      end
      nil
    end

    def parts_of(value)
      if kind?(Array, value) then value
      elsif kind?(Hash, value) then value.to_a
      elsif kind?(Struct, value) then value.to_a
      elsif kind?(Data, value) then value.to_h.to_a
      elsif kind?(Range, value) then [value.begin, value.end]
      end
    end

    def kind?(type, value) = Symbolic::KIND_OF.bind_call(type, value)
  end
end
