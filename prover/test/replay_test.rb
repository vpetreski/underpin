require_relative "support/helper"
require "tempfile"

class ReplayTest < Minitest::Test
  S = Underpin::Schema.define { integer :x, 0..1_000; boolean :flag }

  # Every leaf is run on the real method at both ends of every range and at the literals inside.
  def test_where_it_replays
    seen = []
    method = lambda do |f|
      x = f.x
      seen << x unless Underpin::Symbolic.symbolic?(x)
      x > 500 && x != 700 ? 1 : 2
    end
    tree = Trace.run(S, literals: [77, 5_000], &method)
    assert_empty [0, 77, 500, 501, 699, 700, 701, 1_000] - seen
    refute_includes seen, 5_000
    assert_includes tree.literals, 700
    assert_equal [__FILE__], tree.sources
    assert_operator tree.replays, :>=, 8
  end

  def test_literals_of_a_helper_in_another_file
    Tempfile.create(["helper", ".rb"]) do |file|
      file.write("module ReplayHelper\n  def self.special?(x) = 613.eql?(x)\nend\n")
      file.close
      load file.path
      assert_refused(S, operation: :replay) { |f| ReplayHelper.special?(f.x) }
    end
  end

  def test_literals_of_a_file_that_only_holds_constants
    Tempfile.create(["constants", ".rb"]) do |file|
      file.write("LUCKY = 614\n")
      file.close
      load file.path
      assert_equal 1, Trace.run(S) { |f| LUCKY.eql?(f.x) }.size # the limit of the replay, and why `sources` exists
      assert_refused(S, operation: :replay, sources: [file.path]) { |f| LUCKY.eql?(f.x) }
      assert_refused(S, by: Isolated, field: :x) { |f| LUCKY.eql?(f.x) }
    end
  end
end
