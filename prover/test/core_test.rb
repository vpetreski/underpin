require_relative "support/helper"
require "open3"
require "rbconfig"

# The core has to load where there is no Prism, no JSON and no gem: in a page. A process without them stands in.
class CoreTest < Minitest::Test
  LIB = File.expand_path("../lib", __dir__)

  USE = <<~RUBY
    s = Underpin::Schema.define { integer :x, 0..9 }
    a, b = [->(f) { f.x > 5 }, ->(f) { f.x > 6 }].map { |m| Underpin::Diagram.from(Underpin::Trace.run(s, literals: [3], &m)) }
    puts Underpin::Compare.call(a, b).witness.facts
    begin
      Underpin::Trace.run(s) { |f| f.x.odd? }
    rescue Underpin::NotProvable => refusal
      puts refusal.line
    end
    puts $LOADED_FEATURES.grep(/prism|json|socket|date/).size, defined?(Underpin::Isolated).inspect
    puts Underpin::Bound.upper(mismatches: 0, requests: 4741) <= 0.001
  RUBY
  SAYS = "{x: 6}\npage.rb:5\n0\nnil\ntrue\n".freeze

  def ruby(code) = Open3.capture2e(RbConfig.ruby, "--disable-gems", "-W", "-", stdin_data: code)[0]

  def test_it_loads_alone
    assert_equal SAYS, ruby("require #{"#{LIB}/underpin/core".inspect}\neval(#{USE.inspect}, TOPLEVEL_BINDING, 'page.rb')")
  end

  def test_it_loads_without_a_file_system
    files = File.read("#{LIB}/underpin/core.rb").scan(/require_relative "(\w+)"/).flatten
    evals = files.map { |f| "eval(#{File.read("#{LIB}/underpin/#{f}.rb").inspect}, TOPLEVEL_BINDING, 'underpin/#{f}.rb')\n" }
    assert_equal SAYS, ruby("#{evals.join}eval(#{USE.inspect}, TOPLEVEL_BINDING, 'page.rb')")
  end

  # Only what the trace guards may be named outside of the two files of the isolated process.
  def test_the_core_requires_nothing
    files = Dir["#{LIB}/underpin/*.rb"].reject { |f| %w[core prover sources isolated hidden_inputs silent_operations].include?(File.basename(f, ".rb")) }
    files.each { |f| refute_match(/^\s*require/, File.read(f), f) }
  end
end
