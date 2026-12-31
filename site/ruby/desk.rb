# frozen_string_literal: true

require "digest/sha2" # built in; the browser's Ruby has no digest.rb that would find it later
require "json"
require_relative "../prover/underpin/core"
require_relative "../appetite/evaluator"
require_relative "../legacy"

# What the page asks of Ruby. The prover, the evaluator and the old method are the repository's own files; this only
# hands the values over and puts the results into words that JavaScript can read.
class Desk
  def initialize(cut)
    @schema = schema(cut["schema"])
    @applicant = read(cut["applicant"])
    @literals = cut["literals"]
    @services = {}
  end

  # The old method does not change on this page, so it is traced once.
  # `about` names the fields that were edited last, `carrier` the one on the table. Both only choose the section.
  def prove(document, about, carrier)
    service = service_for(document)
    @old ||= Underpin::Diagram.from(Underpin::Trace.run(@schema, literals: @literals) { |facts| Appetite::Legacy.decide(facts) })
    literals = [*@literals, *numbers(document["carriers"])].uniq
    new = Underpin::Diagram.from(Underpin::Trace.run(@schema, literals:) { |facts| service.decide(facts) })
    result = Underpin::Compare.call(@old, new)
    @sections = Section.new(@schema, @old, new, result, about.map(&:to_sym))
    { ok: true, equal: result.equal?, rulebook: service.rulebook.id,
      paths: [@old, new].map { |side| side.tree.size }, replays: [@old, new].sum { |side| side.tree.replays },
      nodes: [@old, new].map(&:size), applicants: applicants.to_s,
      regions: result.regions.map { |region| region(region) },
      witness: result.witness && region(result.regions.find { |region| region.witness.facts == result.witness.facts }),
      section: section(carrier)[:section] }
  end

  # The section of the last proof. While both sides agree it goes through an ordinary applicant of that carrier.
  def section(carrier) = { ok: true, section: @sections.show({ **@applicant, carrier: carrier.to_sym }) }

  # Simulated requests, answered by the real old method and the real evaluator.
  def traffic(document, count, seed)
    service = service_for(document)
    requests = Traffic.new(seed, @schema)
    pairs = Array.new(count) do
      facts = requests.next
      [Appetite::Legacy.decide(facts), service.decide(facts)]
    end
    wrong = pairs.count { |old, new| Underpin::Answer.deciding(old) != Underpin::Answer.deciding(new) }
    { ok: true, rulebook: service.rulebook.id, requests: count, mismatches: wrong,
      shown: pairs.first(12).map { |pair| pair.map { |answer| answer[:outcome] } } }
  end

  def bound(mismatches, requests)
    # In millionths and rounded up, because the page is given whole numbers.
    { ok: true, millionths: (Underpin::Bound.upper(mismatches:, requests:) * 1_000_000).ceil }
  end

  # Everything the page may send comes through here; a refusal is an answer too.
  def self.answer
    JSON.generate(yield)
  rescue Appetite::Rulebook::Invalid, Underpin::NotProvable, ArgumentError => error
    JSON.generate({ ok: false, error: error.class.name, message: error.message.gsub(/[^ -~]/, "?") })
  end

  private

  def schema(fields)
    Underpin::Schema.define do
      fields.each do |field|
        name, missing = field["name"].to_sym, field["missing"]
        next integer(name, field["from"]..field["to"], missing:) if field["from"]

        enum(name, name == :class_code ? field["values"] : field["values"].map(&:to_sym), missing:)
      end
      valid { |facts| facts.quoted_on <= facts.effective_on }
    end
  end

  def service_for(document)
    id = Digest::SHA256.hexdigest(Appetite::Rulebook.canonical(document))
    @services[id] ||= Appetite::Evaluator.new(Appetite::Rulebook.new(document, id:))
  end

  def read(written)
    written.to_h { |name, value| [name.to_sym, value.is_a?(String) && name != "class_code" ? value.to_sym : value] }
  end

  def region(region)
    { conditions: region.conditions.to_h { |name, words| [name, name.end_with?("_on") ? dated(words) : words] }, old: region.old, new: region.new, facts: shown(region.witness.facts) }
  end

  def shown(facts) = facts.to_h { |name, value| [name, name.end_with?("_on") ? Date.jd(value).iso8601 : value] }

  # The prover counts days; "2,461,407 or more" is a date for a reader.
  def dated(words) = words.gsub(/\d,\d{3},\d{3}/) { |day| Date.jd(day.delete(",").to_i).iso8601 }

  def numbers(value)
    case value
    when Integer then [value]
    when Array then value.flat_map { |item| numbers(item) }
    when Hash then value.flat_map { |key, item| key == "before" ? [Date.iso8601(item).jd] : numbers(item) }
    else []
    end
  end

  # How many applicants the schema allows. The two dates have to be in order: n * (n + 1) / 2 pairs.
  def applicants
    @schema.fields.reject { |field| field.name == :effective_on }.reduce(1) do |all, field|
      size = field.high - field.low + 1
      all * (field.name == :quoted_on ? size * (size + 1) / 2 : size)
    end
  end

  # One applicant, one field varied over its whole range, both answers side by side. Where the two strips do not
  # match, the answers differ.
  class Section
    def initialize(schema, old, new, result, about)
      @schema, @old, @new, @result, @about = schema, old, new, result, about
    end

    # A field of the last edit comes first, if it can explain the result: both answers match in one place of its range
    # and differ in another.
    def show(applicant)
      facts = @result.witness&.facts || applicant
      region = @result.regions.find { |item| item.witness.facts == facts }
      names = region ? region.conditions.keys : [*@about, :revenue]
      names = names.sort_by.with_index { |name, place| [@about.include?(name) ? 0 : 1, @schema[name].finite? ? 1 : 0, place] }
      sections = names.lazy.map { |name| { field: name, parts: parts(facts, @schema[name]) } }
      sections.find { |section| section[:parts].map { |part| part[:same] }.uniq.size > 1 } || sections.first
    end

    private

    def parts(facts, field)
      starts = [*cuts(@old, field), *cuts(@new, field), *order(facts, field)].uniq.sort
      ends = [*starts.drop(1).map { |start| start - 1 }, field.high]
      all = starts.zip(ends).filter_map do |from, to|
        someone = { **facts, field.name => field.value(from) }
        next unless @schema.valid?(someone)

        old, new = [@old, @new].map { |diagram| diagram.decide(someone) }
        same = Underpin::Answer.deciding(old) == Underpin::Answer.deciding(new)
        { from:, to:, old: old[:outcome], new: new[:outcome], same:, here: field.position(facts[field.name]).between?(from, to) }
      end
      (field.finite? ? all : joined(all)).map { |part| worded(part, field) }
    end

    def cuts(diagram, field)
      return field.starts if field.finite?

      found, seen, waiting = field.starts.dup, {}, [diagram.root]
      while (node = waiting.pop)
        next if node.end? || seen[node.id]

        seen[node.id] = true
        found.concat(node.starts) if node.level == field.level
        waiting.concat(node.children)
      end
      found
    end

    # The validity constraint cuts the range of a date at the other date.
    def order(facts, field)
      case field.name
      when :effective_on then [facts[:quoted_on]]
      when :quoted_on then [facts[:effective_on] + 1].select { |day| day <= field.high }
      else []
      end
    end

    def joined(parts)
      parts.slice_when { |a, b| a.values_at(:old, :new, :same) != b.values_at(:old, :new, :same) || a[:to] + 1 != b[:from] }.map do |same|
        { **same.first, to: same.last[:to], here: same.any? { |part| part[:here] } }
      end
    end

    def worded(part, field)
      from, to = part.values_at(:from, :to).map { |position| value(field, position) }
      { **part, from:, to: }
    end

    def value(field, position)
      value = field.value(position)
      value && field.name.end_with?("_on") ? Date.jd(value).iso8601 : value
    end
  end

  # Invented requests. Most applicants are ordinary; one in five rounds revenue to ten thousand dollars, one answer in
  # fifty is missing. Nothing here knows where the limits of a rule are.
  class Traffic
    FIRST_DAY = Date.iso8601("2026-10-01").jd

    def initialize(seed, schema)
      @random = Random.new(seed)
      @values = %i[carrier line state class_code].to_h { |name| [name, schema[name].starts.map { |at| schema[name].value(at) }] }
    end

    def next
      quoted = FIRST_DAY + @random.rand(0..180)
      given = {
        carrier: pick(@values[:carrier]), line: pick(@values[:line]), state: pick(@values[:state]),
        class_code: pick(@values[:class_code]), kind: pick(%i[new_business new_business renewal]),
        quoted_on: quoted, effective_on: quoted + @random.rand(0..60),
        revenue: sometimes(revenue), employees: sometimes(size(1, 120)),
        loss_count_3y: sometimes([size(1, 8) - 1, 0].max), loss_total_3y: sometimes(size(1, 60_000) - 1)
      }
      Appetite::Inputs.new(**Appetite::Inputs.members.to_h { |name| [name, given[name]] })
    end

    private

    def pick(list) = list[@random.rand(list.size)]
    def sometimes(value) = @random.rand(50).zero? ? nil : value

    # Small ones are common, large ones are rare.
    def size(from, to) = (from * ((to.fdiv(from))**@random.rand)).round

    def revenue
      dollars = size(40_000, 25_000_000)
      @random.rand(5).zero? ? dollars.round(-4) : dollars
    end
  end
end
