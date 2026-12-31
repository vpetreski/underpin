require "etc"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

# A test is worth what it notices. Each line breaks one thing in a copy of the prover and names the test file that
# must then fail: [file, what stands there, what is put in its place, test].
BROKEN = {
  "floor division moves the bound" => ["symbolic", "when :/ then limit * k", "when :/ then limit * k + 1", "trace_operations"],
  "multiplication rounds the bound down" => ["symbolic", "-(-limit).div(k)", "limit.div(k)", "trace_operations"],
  "minus works as plus" => ["symbolic", "__step__(:+, -__constant__(other, :-))", "__step__(:+, __constant__(other, :-))", "trace_operations"],
  "a negative factor is accepted" => ["symbolic", "return other if __constant__(other, operation) > 0", "return __constant__(other, operation)", "trace_operations"],
  "! is not refused" => ["symbolic", "%i[! equal?", "%i[equal?", "trace_operations"],
  "a returned field is accepted" => ["answer", "return value.__refuse__(:return, \"the answer contains the value of a field\") if Symbolic.symbolic?(value)", "return 0 if Symbolic.symbolic?(value)", "trace_operations"],
  "the line is not the caller's" => ["not_provable", "!l.path.start_with?(LIBRARY, \"<internal:\")", "l.path.start_with?(LIBRARY)", "trace_operations"],
  "missing is never tried" => ["field", "(@missing_at ? [@low, @missing_at] : [@low])", "[@low]", "silent_cases"],
  "a missing boolean is never tried" => ["field", "@high = @missing_at || last", "@high = values ? last : @missing_at || last", "silent_cases"],
  "a refusal is a StandardError and not kept" => ["execution", "raise @refusal if @refusal\n      raise unless error.is_a?(StandardError)", "raise unless error.is_a?(StandardError)", "refusal"],
  "a rescued refusal is forgotten" => ["execution", "Execution.current = nil\n      raise @refusal if @refusal", "Execution.current = nil", "refusal"],
  "questions of two runs are not compared" => ["explorer", "one.log == two.log && ", "", "refusal"],
  "answers of two runs are not compared" => ["explorer", " && one.answer.eql?(two.answer)", "", "refusal"],
  "a kept value is accepted" => ["run", "return if Execution.current.equal?(self)", "return", "refusal"],
  "the budget is ignored" => ["explorer", "if @leaves.size >= @budget", "if false", "refusal"],
  "a wrong leaf passes the replay" => ["replay", "next if real.eql?(leaf.answer)", "next", "silent_cases"],
  "literals are not replayed" => ["replay", "[from, to, *literals[first...last]]", "[from, to]", "replay"],
  "the lower end is not replayed" => ["replay", "[from, to, *literals[first...last]]", "[to, *literals[first...last]]", "replay"],
  "helpers are not searched for literals" => ["sources", "paths[point.path] = true", "paths[$PROGRAM_NAME] = true", "replay"],
  "equal neighbours are not merged" => ["nodes", "i.zero? || !children[i].equal?(children[i - 1])", "true", "diagram"],
  "nodes are not shared" => ["nodes", "@nodes[[level, starts, children.map(&:id)]] ||= Node.new", "@nodes[[level, starts, children.map(&:id)]] = Node.new", "diagram"],
  "a second question about a field is not cut" => ["diagram", "return [[from, child]] unless child.level == level", "return [[from, child]]", "diagram"],
  "one split is forgotten" => ["nodes", "splitting.flat_map(&:starts)", "splitting.first.starts", "diagram"],
  "the constraint is ignored" => ["constraint", "one.differences.each do", "[].each do", "constraint"],
  "ranges of the constraint are ignored" => ["constraint", "return ranges unless limits", "return ranges", "constraint"],
  "a gap in a range is jumped into" => ["constraint", "return from > position ? from : position if to >= position", "return position if to >= position", "constraint"],
  "an empty constraint is accepted" => ["schema", "if @constraint.empty?", "if false", "schema"],
  "some witness instead of the smallest" => ["compare", ".min_by {", ".max_by {", "brute_force"],
  "a changed region is lost" => ["compare", "parts.map { |from, to, _| [from, to] }", "parts.first(1).map { |from, to, _| [from, to] }", "brute_force"],
  "a planted mistake at the edge is missed" => ["compare", "return @nodes.end_with(nil) if old.equal?(new)", "return @nodes.end_with(nil) if old.equal?(new) || (!old.end? && !new.end? && old.starts.size == new.starts.size)", "mutation"],
  "the field asked for is ignored" => ["answer", "[answer[:outcome], answer[:field]]", "answer[:outcome]", "compare"],
  "another reason blocks" => ["answer", "[answer[:outcome], answer[:field]]", "answer", "compare"],
  "the witness is not run for real" => ["compare", "return witness if real ==", "return witness if true || real ==", "compare"],
  "the clock is not guarded" => ["hidden_inputs", "      guard_clock\n", "", "isolated"],
  "random is not guarded" => ["hidden_inputs", "      guard_random\n", "", "isolated"],
  "files and environment are not guarded" => ["hidden_inputs", "      guard_system\n", "", "isolated"],
  "the network is not guarded" => ["hidden_inputs", "      guard_named(SOCKETS, \"network\", :singleton)\n", "", "isolated"],
  "the database is not guarded" => ["hidden_inputs", "      guard_named(STORES, \"database or cache\", :instance)\n", "", "isolated"],
  "silent questions are not guarded" => ["isolated", "        SilentOperations.guard\n", "", "silent_cases"],
  "lookups by identity are not guarded" => ["silent_operations", "[Hash, Set].each", "[].each", "silent_cases"],
  "the bound ignores how often it is read" => ["bound", "log_m >= -Math.log(alpha)", "log_m >= 0", "bound"],
  "the bound forgets the mismatches" => ["bound", "log_beta(a + mismatches, b + requests - mismatches)", "log_beta(a, b + requests)", "bound"],
  "the core needs JSON" => ["version", "module Underpin\n", "require \"json\"\nmodule Underpin\n", "core"]
}.freeze

ROOT = File.expand_path("../..", __dir__)

def noticed?(file, from, to, test)
  Dir.mktmpdir do |copy|
    %w[lib test].each { |part| FileUtils.cp_r("#{ROOT}/#{part}", copy) }
    path = "#{copy}/lib/underpin/#{file}.rb"
    source = File.read(path)
    raise "#{file}: nothing to break at #{from.inspect}" unless source.scan(from).size == 1
    File.write(path, source.sub(from) { to })
    output, status = Open3.capture2e({ "PAIRS" => "200" }, RbConfig.ruby, "-I#{copy}/test", "#{copy}/test/#{test}_test.rb")
    # A copy that is not even Ruby any more would fail too, and show nothing. A refusal while loading does count.
    raise "#{file}: the broken copy does not run\n#{output}" unless output.match?(/\d+ runs, |NotProvable/)
    !status.success?
  end
end

waiting = Queue.new(BROKEN.to_a).close
missed = Queue.new
Array.new([Etc.nprocessors / 2, 1].max) do
  Thread.new { while (name, change = waiting.pop) do missed << name unless noticed?(*change) end }
end.each(&:join)
missed = Array.new(missed.size) { missed.pop }
puts "#{BROKEN.size - missed.size} of #{BROKEN.size} broken provers were noticed"
abort "not noticed: #{missed.sort.join("; ")}" unless missed.empty?
