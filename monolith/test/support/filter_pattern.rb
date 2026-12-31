# frozen_string_literal: true

require "json"
require "strscan"

# The filter patterns of CloudWatch Logs, as much of them as the alarms use. Anything else is an error, so that no pattern
# is half understood.
class FilterPattern
  TOKEN = /\s*(&&|\|\||[{}()]|=|IS|TRUE|FALSE|"[^"*\\]*"|\$(?:\.\w+)+)/

  # The patterns as Terraform has them. => { "different" => FilterPattern, ... }
  def self.of(terraform)
    File.read(terraform).scan(/^\s*(\S+) = \{\s*pattern\s*=\s*("(?:\\.|[^"\\])*")/).to_h { |name, text| [name, new(JSON.parse(text))] }
  end

  def initialize(text)
    scanner = StringScanner.new(text)
    @words = []
    @words << (scanner.scan(TOKEN) ? scanner[1] : raise(ArgumentError, "cannot read #{scanner.rest}")) until scanner.eos?
    take("{")
    @holds = any
    take("}")
    raise ArgumentError, "more than one pattern: #{text}" if @words.any?
  end

  # `line` is what a container wrote. The CloudWatch add-on puts it under `log_processed`.
  def match?(line) = @holds.call({ "log_processed" => JSON.parse(line) })

  private

  def take(*wanted) = wanted.include?(@words.first) ? @words.shift : raise(ArgumentError, "#{wanted.join(" or ")} expected, not #{@words.first}")
  def any = joined("||", :any?) { all }
  def all = joined("&&", :all?) { term }

  def joined(word, how)
    parts = [yield]
    parts << yield while @words.first == word && @words.shift
    ->(event) { parts.public_send(how) { |part| part.call(event) } }
  end

  def term
    return any.tap { take(")") } if @words.first == "(" && @words.shift

    path = @words.shift.delete_prefix("$.").split(".")
    value = take("=", "IS") == "=" ? JSON.parse(@words.shift) : take("TRUE", "FALSE") == "TRUE"
    ->(event) { event.dig(*path) == value }
  end
end
