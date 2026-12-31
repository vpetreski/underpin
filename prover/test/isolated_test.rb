require_relative "support/helper"
require "tempfile"
require "open3"
require "socket"
require "securerandom"
require "date"

# Stands for the driver of a real database, which this suite has no use for.
module PG
  class Connection
    def exec(_sql) = [{ "limit" => 5 }]
  end
end

class IsolatedTest < Minitest::Test
  S = Underpin::Schema.define { integer :x, 0..9 }
  DATABASE = PG::Connection.new

  # The value read is thrown away or never changes, so running twice cannot find any of these.
  HIDDEN = {
    "Time.now" => -> { Time.now }, "Time.new" => -> { Time.new }, "Date.today" => -> { Date.today }, "DateTime.now" => -> { DateTime.now },
    "Process.clock_gettime" => -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }, "Process.pid" => -> { Process.pid },
    "rand" => -> { rand }, "Kernel.rand" => -> { Kernel.rand(3) }, "Random.rand" => -> { Random.rand }, "Random.new" => -> { Random.new(1) },
    "SecureRandom.hex" => -> { SecureRandom.hex }, "sample" => -> { [1].sample }, "shuffle" => -> { [1].shuffle },
    "ENV[]" => -> { ENV["HOME"] }, "ENV.fetch" => -> { ENV.fetch("HOME", nil) }, "ENV.key?" => -> { ENV.key?("HOME") }, "ENV.to_h" => -> { ENV.to_h },
    "File.read" => -> { File.read(__FILE__) }, "File.open" => -> { File.open(__FILE__) { 1 } }, "File.exist?" => -> { File.exist?(__FILE__) },
    "File.mtime" => -> { File.mtime(__FILE__) }, "File.new" => -> { File.new(__FILE__) }, "IO.read" => -> { IO.read(__FILE__) }, "open" => -> { open(__FILE__) },
    "File.foreach" => -> { File.foreach(__FILE__) { 1 } }, "Dir.glob" => -> { Dir.glob("*") }, "Dir[]" => -> { Dir["*"] }, "$stdin.read" => -> { $stdin.read }, "gets" => -> { gets },
    "backticks" => -> { `true` }, "system" => -> { system("true") }, "Open3" => -> { Open3.capture2("true") },
    "TCPSocket" => -> { TCPSocket.new("localhost", 1) }, "Socket.tcp" => -> { Socket.tcp("localhost", 1) }, "Socket.gethostname" => -> { Socket.gethostname },
    "Addrinfo.getaddrinfo" => -> { Addrinfo.getaddrinfo("localhost", 1) }, "Thread" => -> { Thread.new { 1 } },
    "database" => -> { DATABASE.exec("select 1") }, "new database connection" => -> { PG::Connection.new }
  }.freeze

  HIDDEN.each do |name, read|
    define_method("test_refuses_#{name}") do
      refusal = assert_refused(S, by: Isolated) { |f| read.call rescue nil; f.x > 5 }
      assert_match(/hidden input/, refusal.message)
      assert_match(/isolated_test\.rb:\d+\z|open3\.rb:\d+\z|socket\.rb:\d+\z/, refusal.line)
    end
  end

  def test_a_refusal_does_not_print_the_environment
    refusal = assert_refused(S, by: Isolated, operation: "ENV.[]") { |f| ENV["HOME"] }
    assert_operator refusal.message.size, :<, 300
  end

  def test_what_only_looks_like_a_hidden_input_still_works
    assert_traced_right(S, { x: (0..9).to_a }, by: Isolated) do |f|
      [Date.new(2027, 1, 1).year, Time.new(2027, 1, 1).year, File.join("a", "b"), File.basename("a/b.rb"), [3, 1].sort, { a: 1 }[:a], f.x > 5]
    end
  end

  def test_the_constraint_is_traced_again_with_the_guards
    limit = "8".to_i
    s = schema { integer :x, 0..9; valid { |f| !limit.eql?(f.x) } }
    assert_refused(s, by: Isolated, field: :x) { |_| 1 }
  end

  def test_nothing_is_guarded_in_this_process
    before = [Time.singleton_class, ENV.singleton_class, Integer, Module, Hash, Kernel].map(&:ancestors)
    Isolated.run(S) { |f| f.x > 5 }
    assert_equal before, [Time.singleton_class, ENV.singleton_class, Integer, Module, Hash, Kernel].map(&:ancestors)
    assert_kind_of Time, Time.now
  end

  def test_it_brings_back_the_same_tree
    method = ->(f) { case f.x when 0..3 then :low when 7 then :seven else :high end }
    here, there = Trace.run(S, &method), Isolated.run(S, &method)
    assert_equal here.to_s, there.to_s
    assert_equal [here.literals, here.sources, here.replays], [there.literals, there.sources, there.replays]
    assert_same Diagram.from(here).root, Diagram.from(there).root
  end

  def test_a_crash_of_the_child_is_not_a_result
    error = assert_raises(RuntimeError) { Isolated.run(S) { |_| exit!(3) } }
    assert_match(/without a result/, error.message)
  end
end
