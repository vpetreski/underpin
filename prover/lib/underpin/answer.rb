module Underpin
  # A traced method that raises has shown what it does with that applicant. Both sides must then raise the same.
  Raised = Data.define(:error) do
    def to_s = "raises #{error}"
  end

  module Answer
    CLASS_OF = ::Kernel.instance_method(:class)

    module_function

    # A frozen copy made of plain values only. Anything else could hide a symbolic integer or change later.
    def plain(value, execution)
      return value.__refuse__(:return, "the answer contains the value of a field") if Symbolic.symbolic?(value)
      case value
      when nil, true, false, Integer, Float, Symbol then value
      when String then String.new(value).freeze
      when Array then value.map { |v| plain(v, execution) }.freeze
      when Hash then value.to_h { |k, v| [plain(k, execution), plain(v, execution)] }.freeze
      else execution.refuse("an answer must be made of plain values, not #{CLASS_OF.bind_call(value)}", operation: :return)
      end
    end

    # The part that must be equal. The reason is text for a person and does not block.
    def deciding(answer)
      answer.is_a?(Hash) && answer.key?(:outcome) ? [answer[:outcome], answer[:field]] : answer
    end

    def describe(answer)
      return answer.is_a?(Raised) ? answer.to_s : answer.inspect unless answer.is_a?(Hash) && answer.key?(:outcome)
      text = answer[:outcome].to_s
      text += " #{answer[:field]}" if answer[:field]
      text += " (#{answer[:reason]})" if answer[:reason]
      text
    end
  end
end
