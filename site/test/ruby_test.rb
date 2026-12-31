# frozen_string_literal: true

# The Ruby side of the page, without a browser:
#
#   ruby site/test/ruby_test.rb
#
# It proves that the page's cut answers like the files it was cut from, and that the small stand-ins for two libraries
# do what the real ones do.

require "minitest/autorun"
require "fileutils"
require "open3"
require "tmpdir"
require_relative "../cut/cut"
require_relative "../../monolith/packs/appetite/app/public/appetite/legacy"
require_relative "../../appetite/lib/appetite/evaluator"
require_relative "../../prover/lib/underpin/prover"

SITE = File.expand_path("..", __dir__)

# The cut method and the original have the same name, so the cut one lives in a module of its own.
module CutOut
  path = File.join(SITE, "cut/legacy.rb")
  module_eval(File.read(path), path)
end

# The library of the same name is loaded as well, so the stand-ins live in modules of their own too.
module Small
  %w[date json].each { |name| module_eval(File.read(File.join(SITE, "ruby/#{name}.rb")), "#{name}.rb") }
end

module Desktop
  module_function

  def cut = @cut ||= JSON.parse(File.read(File.join(SITE, "cut/cut.json")))

  # One object for all, because only proofs over the same schema can be compared.
  def schema
    fields = cut["schema"]
    @schema ||= Underpin::Schema.define do
      fields.each do |field|
        name, missing = field["name"].to_sym, field["missing"]
        next integer(name, field["from"]..field["to"], missing:) if field["from"]

        enum(name, name == :class_code ? field["values"] : field["values"].map(&:to_sym), missing:)
      end
      valid { |facts| facts.quoted_on <= facts.effective_on }
    end
  end

  def service(document)
    id = Digest::SHA256.hexdigest(Appetite::Rulebook.canonical(document))
    Appetite::Evaluator.new(Appetite::Rulebook.new(document, id:))
  end

  def with(book, preset)
    changed = JSON.parse(JSON.generate(book))
    changed["classes"].merge!(preset["classes"])
    changed["carriers"][preset["carrier"]][preset["at"], preset["remove"]] = preset["insert"] if preset["at"]
    changed
  end

  def trace(&) = Underpin::Diagram.from(Underpin::Isolated.run(schema, &))
end

class CutTest < Minitest::Test
  def test_the_committed_files_are_what_the_script_cuts
    Cut.files.each { |name, bytes| assert_equal bytes, File.read(File.join(SITE, "cut", name)), "run: ruby site/cut/cut.rb" }
  end

  # All four in closed processes: the cut method, the original one, the cut rulebook and the published one.
  def test_the_cut_answers_like_the_original_for_every_applicant_of_the_page
    published, reduced = [Cut.book(1), Desktop.cut["rulebook"]].map { |book| Desktop.service(book) }
    cut = Desktop.trace { |facts| CutOut::Appetite::Legacy.decide(facts) }
    {
      "legacy.rb" => Desktop.trace { |facts| Appetite::Legacy.decide(facts) },
      "v01.json" => Desktop.trace { |facts| published.decide(facts) },
      "the reduced rulebook" => Desktop.trace { |facts| reduced.decide(facts) }
    }.each do |name, other|
      result = Underpin::Compare.call(cut, other)
      assert result.equal?, "#{name} differs: #{result.witness&.facts}"
    end
  end

  # Not through the prover: random applicants at and beside every limit. The fields that the page leaves out are filled
  # with anything that is allowed, because neither carrier may look at them.
  def test_the_cut_answers_like_the_original_for_random_applicants
    random = Random.new(1930)
    limits = [*Desktop.cut["literals"], 5_000_999, 7_000_000, 10_000_999] # whole thousands make limits of their own
    outcomes = Array.new(40_000) do
      facts = Appetite::Fields::DOMAIN.to_h do |name, domain|
        page = Desktop.cut["schema"].find { |field| field["name"] == name.to_s }
        domain = page["values"].map { |value| name == :class_code ? value : value.to_sym } if page && page["values"]
        next [name, nil] if Appetite::Fields::OPTIONAL.key?(name) && random.rand(12).zero?
        next [name, domain.to_a.sample(random:)] unless domain.is_a?(Range)

        [name, (random.rand(3).zero? ? random.rand(domain) : limits.sample(random:) + random.rand(-1..1)).clamp(domain.begin, domain.end)]
      end
      facts[:quoted_on], facts[:effective_on] = facts.values_at(:quoted_on, :effective_on).sort
      facts = Appetite::Facts.new(**facts)
      assert_equal Appetite::Legacy.decide(facts), CutOut::Appetite::Legacy.decide(facts), facts.inspect
      Appetite::Legacy.decide(facts)[:outcome]
    end
    assert_equal %i[accept decline needs_answer not_offered refer], outcomes.uniq.sort
  end

  # A preset is the change that the next published version made, and nothing else.
  def test_each_preset_turns_its_version_into_the_next_one
    Desktop.cut["presets"].each do |preset|
      before, after = [preset["number"], preset["version"]].map { |version| Cut.rulebook(Cut.book(version)) }
      assert_equal after.except("version"), Desktop.with(before, preset).except("version")
    end
  end
end

class StandInTest < Minitest::Test
  def test_every_day_of_the_declared_range
    (Date.new(2000, 1, 1)..Date.new(2099, 12, 31)).each do |day|
      small = Small::Date.iso8601(day.iso8601)
      assert_equal day.jd, small.jd
      assert_equal day.iso8601, Small::Date.jd(day.jd).iso8601
    end
  end

  def test_what_is_no_day_is_refused
    ["2027-02-29", "2027-13-01", "2027-00-10", "2027-04-31", "27-01-01", "2027-1-1", "", "2027-01-01\n"].each do |text|
      assert_raises(ArgumentError, text.inspect) { Small::Date.iso8601(text) }
    end
  end

  def test_json_is_written_like_the_real_library_writes_it
    [nil, true, -5, 10**40, "a \"b\" \\ c\nd", :word, [], {}, [1, [nil, { a: "b", "c" => [false] }]], Desktop.cut].each do |value|
      assert_equal JSON.generate(value), Small::JSON.generate(value)
    end
  end

  def test_json_refuses_what_it_does_not_know
    [1.5, "\u00e9", "\t", Object.new].each { |value| assert_raises(Small::JSON::GeneratorError) { Small::JSON.generate(value) } }
  end
end

# The desk itself, with the stand-ins, in the folder that the browser sees and in a Ruby without anything else.
class DeskTest < Minitest::Test
  FILES = {
    "prover/lib/underpin/*.rb" => "prover/underpin", "appetite/lib/appetite/{evaluator,inputs}.rb" => "appetite",
    "site/cut/legacy.rb" => ".", "site/ruby/*.rb" => "ruby"
  }.freeze

  def ask(*calls)
    Dir.mktmpdir do |folder|
      FILES.each { |from, to| FileUtils.cp(Dir[File.join(Cut::ROOT, from)], FileUtils.mkdir_p(File.join(folder, to))) }
      script = "require 'desk'; desk = Desk.new(#{Desktop.cut.inspect})\n" + calls.map { |call| "puts Desk.answer { desk.#{call} }\n" }.join
      output, errors, status = Open3.capture3(RbConfig.ruby, "--disable-gems", "-I", File.join(folder, "ruby"), "-", stdin_data: script)
      assert status.success?, errors
      output.lines.map { |line| JSON.parse(line) }
    end
  end

  def test_the_opening_proof
    proof, = ask("prove(#{Desktop.cut["rulebook"].inspect}, [], 'velloway')")
    assert_equal [true, true, [], nil], proof.values_at("ok", "equal", "regions", "witness")
    assert_equal proof["nodes"].uniq.size, 1
    assert proof["section"]["parts"].all? { |part| part["same"] }
  end

  def test_each_preset_is_found_with_an_applicant_who_has_two_answers
    presets = Desktop.cut["presets"]
    books = presets.map { |preset| Desktop.with(Desktop.cut["rulebook"], preset) }
    ask(*books.map { |book| "prove(#{book.inspect}, [], 'velloway')" }).each_with_index do |proof, i|
      refute proof["equal"]
      assert_equal presets[i]["carrier"], proof["witness"]["facts"]["carrier"]
      refute_equal proof["witness"]["old"], proof["witness"]["new"]
      parts = proof["section"]["parts"]
      assert_equal 1, parts.count { |part| part["here"] }
      refute parts.find { |part| part["here"] }["same"]
    end
  end

  def test_traffic_and_the_bound
    book = Desktop.cut["rulebook"].inspect
    first, again, few, enough = ask("traffic(#{book}, 300, 7)", "traffic(#{book}, 300, 7)", "bound(0, 4_740)", "bound(0, 4_741)")
    assert_equal first, again
    assert_equal [300, 0, 12], [first["requests"], first["mismatches"], first["shown"].size]
    assert_operator few["millionths"], :>, 1000
    assert_operator enough["millionths"], :<=, 1000
  end

  def test_a_rulebook_that_is_none_is_refused_in_words
    broken = JSON.parse(JSON.generate(Desktop.cut["rulebook"]))
    broken["carriers"]["velloway"].pop
    answer, = ask("prove(#{broken.inspect}, [], 'velloway')")
    refute answer["ok"]
    refute_empty answer["message"]
  end
end
