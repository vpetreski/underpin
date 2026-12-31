# frozen_string_literal: true

require "minitest/autorun"
require_relative "../lib/appetite/evaluator"
require_relative "../rulebooks/build"

class RulebookTest < Minitest::Test
  DIRECTORY = File.expand_path("../rulebooks", __dir__)
  Rulebook = Appetite::Rulebook

  def document = RulebookHistory.document(1)
  def parse(document) = Rulebook.parse(Rulebook.canonical(document))

  # Changes one rule of one carrier and expects the rulebook to be refused.
  def refused(carrier = "velloway", index = 0)
    changed = document
    yield changed["carriers"][carrier][index], changed["carriers"][carrier]
    assert_raises(Rulebook::Invalid) { parse(changed) }
  end

  def test_the_files_are_what_the_source_builds
    files = RulebookHistory.files

    assert_equal files.keys.sort, Dir.children(DIRECTORY).grep(/json\z/).sort
    files.each { |name, bytes| assert_equal bytes, File.binread(File.join(DIRECTORY, name)), name }
  end

  def test_the_id_is_the_sha_256_of_the_file
    history = JSON.parse(File.read(File.join(DIRECTORY, "history.json")))

    assert_equal (1..13).to_a, history.map { |entry| entry["version"] }
    assert_equal 13, history.map { |entry| entry["id"] }.uniq.size
    history.each do |entry|
      file = File.join(DIRECTORY, format("v%02d.json", entry["version"]))
      assert_equal Digest::SHA256.file(file).hexdigest, entry["id"]
      assert_equal entry["id"], Rulebook.parse(File.binread(file)).id
    end
  end

  def test_only_canonical_bytes_are_a_rulebook
    bytes = Rulebook.canonical(document)

    assert_equal '{"a":[1,null,true],"b":"x"}', Rulebook.canonical({ "b" => "x", "a" => [1, nil, true] })
    assert_raises(Rulebook::Invalid) { Rulebook.parse("#{bytes}\n") }
    assert_raises(Rulebook::Invalid) { Rulebook.parse(JSON.pretty_generate(document)) }
    assert_raises(Rulebook::Invalid) { Rulebook.canonical({ "a" => 1.5 }) }
    assert_raises(Rulebook::Invalid) { Rulebook.canonical({ "a" => "\u00e9" }) }
  end

  def test_a_carrier_must_always_have_an_answer
    refused { |_, rules| rules.pop }
    refused { |_, rules| rules.clear }
  end

  def test_a_rule_can_only_say_what_the_evaluator_understands
    refused { |rule| rule["when"] = [{ "field" => "colour", "missing" => true }] }
    refused { |rule| rule["when"] = [{ "field" => "revenue", "over" => 5 }] }
    refused { |rule| rule["when"] = [{ "field" => "revenue", "above" => "5" }] }
    refused { |rule| rule["when"] = [{ "field" => "revenue", "above" => 5, "below" => 9 }] }
    refused { |rule| rule["when"] = [{ "field" => "revenue" }] }
    refused { |rule| rule["when"] = [{ "field" => "state", "in" => ["Florida"] }] }
    refused { |rule| rule["when"] = [{ "field" => "state", "in" => [] }] }
    refused { |rule| rule["when"] = [{ "field" => "class", "in" => ["511210"] }] }
    refused { |rule| rule["when"] = [{ "field" => "state", "missing" => true }] }
    refused { |rule| rule["when"] = [{ "field" => "sprinklered", "is" => nil }] }
    refused { |rule| rule["then"]["outcome"] = "maybe" }
    refused { |rule| rule["then"]["outcome"] = "needs_answer" }
    refused { |rule| rule["then"]["field"] = "revenue" }
  end
end
