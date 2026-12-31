# frozen_string_literal: true

# Ruby in the browser comes without its JSON library. This writes what the page needs: plain ASCII text, whole
# numbers, true, false, nil, lists and hashes. Anything else is an error. ruby_test.rb compares it with the real one.
module JSON
  class GeneratorError < StandardError; end

  ESCAPES = { '"' => '\\"', "\\" => "\\\\", "\n" => '\\n' }.freeze

  def self.generate(value)
    case value
    when nil then "null"
    when true, false, Integer then value.to_s
    when String, Symbol then text(value.to_s)
    when Array then "[#{value.map { |item| generate(item) }.join(",")}]"
    when Hash then "{#{value.map { |key, item| "#{text(key.to_s)}:#{generate(item)}" }.join(",")}}"
    else raise GeneratorError, "no JSON for a #{value.class}"
    end
  end

  def self.text(string)
    written = string.gsub(/["\\\n]/, ESCAPES)
    raise GeneratorError, "only plain text" unless written.match?(/\A[ -~]*\z/)

    "\"#{written}\""
  end
  private_class_method :text
end
