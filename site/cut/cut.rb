# frozen_string_literal: true

# Cuts the page's reduced rulebook out of the real files: two carriers, five states, 18 class codes. Nothing is retyped: the old
# method is made of slices of legacy.rb, the rules are those of v01.json, and each preset is the change between two
# published versions of the rulebook. Run it after a change there; site/test/ruby_test.rb compares and proves the result.
#
#   ruby site/cut/cut.rb

require "date"
require "digest"
require "json"
require "prism"

module Cut
  ROOT = File.expand_path("../..", __dir__)
  APPETITE = File.join(ROOT, "monolith/packs/appetite/app/public/appetite")
  RULEBOOKS = File.join(ROOT, "appetite/rulebooks")
  EVALUATOR = %w[evaluator.rb inputs.rb].map { |name| File.join(ROOT, "appetite/lib/appetite", name) }.freeze
  require File.join(APPETITE, "facts")

  CARRIERS = %i[velloway larkmoor].freeze
  STATES = %i[CA FL IL OH TX].freeze
  CLASS_CODES = %w[
    2022-541110 2022-541511 2022-513210 2022-449210 2022-455219 2022-456110 2022-458110 2022-459999 2022-459991 2022-457110
    2022-722511 2022-722410 2022-812112 2022-238220 2017-453998 2017-511210 2017-447110 unknown
  ].freeze
  # In the order in which the old method reads them. Fields that neither carrier looks at are left out.
  FIELDS = %i[carrier line state class_code kind quoted_on effective_on revenue employees loss_count_3y loss_total_3y].freeze
  # The numbers of the mistakes in docs/insurance.md that these two carriers show best.
  PRESETS = { 5 => :velloway, 3 => :velloway, 12 => :velloway, 6 => :larkmoor, 1 => :velloway }.freeze

  module_function

  # The old code, as slices of the original file: both carriers' methods, what they call and the constants they name.
  def legacy
    source = File.read(File.join(APPETITE, "legacy.rb"))
    body = Prism.parse(source).value.statements.body.grep(Prism::ModuleNode).first.body.body.first.body.body
    constants = body.grep(Prism::ConstantWriteNode).to_h { |node| [node.name, node] }
    methods = body.grep(Prism::SingletonClassNode).first.body.body.grep(Prism::DefNode).to_h { |node| [node.name, node] }

    wanted = reach(CARRIERS, methods)
    named = wanted.flat_map { |name| names(methods[name], Prism::ConstantReadNode) }.uniq
    <<~RUBY
      # frozen_string_literal: true

      # Cut out of monolith/packs/appetite/app/public/appetite/legacy.rb by site/cut/cut.rb. Do not edit.

      require "date"
      require "set"

      module Appetite
        module Legacy
      #{constants.values_at(*constants.keys & named).map { |node| slice(source, node) }.join("\n")}

          class << self
      #{decide(source, methods.fetch(:decide))}

            private

      #{(methods.keys & wanted).map { |name| slice(source, methods[name], comments: true) }.join("\n\n")}
          end
        end
      end
    RUBY
  end

  def reach(names, methods)
    all = names.dup
    all.each { |name| (names(methods[name], Prism::CallNode) & methods.keys).each { |called| all << called unless all.include?(called) } }
  end

  def names(node, type)
    found = node.is_a?(type) ? [node.name] : []
    found + node.compact_child_nodes.flat_map { |child| names(child, type) }
  end

  # Whole lines, with the comment lines right above when asked for.
  def slice(source, node, comments: false)
    lines = source.lines
    first = node.location.start_line - 1
    first -= 1 while comments && lines[first - 1].lstrip.start_with?("#")
    lines[first...node.location.end_line].join.chomp
  end

  # The other carriers' lines are dropped, the rest stays as it is.
  def decide(source, node)
    dropped = Appetite::Fields::CARRIERS - CARRIERS
    slice(source, node).lines.reject { |line| dropped.any? { |carrier| line.include?("when :#{carrier} ") } }.join.chomp
  end

  def book(version) = JSON.parse(File.read(File.join(RULEBOOKS, format("v%02d.json", version))))
  def history = JSON.parse(File.read(File.join(RULEBOOKS, "history.json")))

  def rulebook(full = book(1))
    classes = full.fetch("classes").slice(*CLASS_CODES)
    known = { "class" => classes.values.flatten, "state" => STATES.map(&:to_s) }
    carriers = CARRIERS.to_h { |name| [name.to_s, full.fetch("carriers").fetch(name.to_s).map { |rule| trimmed(rule, known) }] }
    { "version" => full.fetch("version"), "classes" => classes, "carriers" => carriers }
  end

  # A list of classes or states loses what no applicant on the page can have. Everything else is the published rule.
  def trimmed(rule, known)
    conditions = rule.fetch("when").map do |given|
      next given unless known.key?(given["field"])

      operator = given.key?("in") ? "in" : "not_in"
      given.merge(operator => given.fetch(operator) & known[given["field"]]).tap { |cut| raise "an empty list in #{rule}" if cut[operator].empty? }
    end
    rule.merge("when" => conditions)
  end

  # Version n + 1 repairs mistake n. The same change is made to version 1, where all twelve are still there.
  def preset(number, carrier)
    first, before, after = [1, number, number + 1].map { |version| rulebook(book(version)) }
    classes = after["classes"].reject { |code, parts| before["classes"][code] == parts }
    old, new = [before, after].map { |version| version["carriers"][carrier.to_s] }
    from = old.zip(new).index { |a, b| a != b }
    entry = history.find { |item| item["quirk"] == number }
    change = { "number" => number, "version" => number + 1, "carrier" => carrier.to_s, "reason" => entry.fetch("reason"), "classes" => classes }
    return change unless from

    kept = old.reverse.zip(new.reverse).index { |a, b| a != b }
    raise "mistake #{number} looks different in version 1" unless first["carriers"][carrier.to_s][from...(old.size - kept)] == old[from...(old.size - kept)]

    change.merge("at" => from, "remove" => old.size - kept - from, "insert" => new[from...(new.size - kept)])
  end

  # An applicant that both carriers want: the one of history.json, without what a mistake needed.
  def applicant
    written = history.find { |item| item["quirk"] == 12 }.fetch("witness")
    plain = history.find { |item| item["quirk"] == 4 }.fetch("witness").slice("quoted_on", "effective_on", "state")
    raw = written.merge(plain).to_h do |name, value|
      value = Date.iso8601(value) if name.end_with?("_on", "_since") && value
      value = value.to_sym if %w[carrier line state kind].include?(name)
      [name.to_sym, value]
    end
    Appetite::Facts.derive(raw).to_h.slice(*FIELDS)
  end

  def schema
    FIELDS.map do |name|
      domain = Appetite::Fields::DOMAIN.fetch(name)
      domain = CARRIERS if name == :carrier
      domain = STATES if name == :state
      domain = CLASS_CODES if name == :class_code
      limits = domain.is_a?(Range) ? { "from" => domain.begin, "to" => domain.end } : { "values" => domain.map(&:to_s) }
      { "name" => name.to_s, **limits, "missing" => Appetite::Fields::OPTIONAL.key?(name) }
    end
  end

  # The browser's Ruby has no parser to find these with, so they are found here.
  def literals(*sources) = sources.flat_map { |source| integers(Prism.parse(source).value) }.uniq.sort

  def integers(node)
    found = node.is_a?(Prism::IntegerNode) ? [node.value] : []
    found + node.compact_child_nodes.flat_map { |child| integers(child) }
  end

  def files
    code = legacy
    data = {
      "schema" => schema, "rulebook" => rulebook, "presets" => PRESETS.map { |number, carrier| preset(number, carrier) },
      "applicant" => applicant, "literals" => literals(code, *EVALUATOR.map { |file| File.read(file) }),
      "whole" => { "carriers" => Appetite::Fields::CARRIERS.size, "states" => Appetite::Fields::STATES.size,
                   "class_codes" => Appetite::Fields::CLASS_CODES.size, "fields" => Appetite::Fields::DOMAIN.size }
    }
    { "legacy.rb" => code, "cut.json" => "#{JSON.pretty_generate(data)}\n" }
  end
end

Cut.files.each { |name, bytes| File.binwrite(File.join(__dir__, name), bytes) } if $PROGRAM_NAME == __FILE__
