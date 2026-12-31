# Small random rulebooks, and an answer to "do these two agree?" that uses nothing of the library: it asks both
# rulebooks about every single applicant. Only the values are shared, never the reasoning.
module Rulebooks
  STATES = %i[ca fl ny].freeze
  DOMAINS = { state: STATES, sprinklered: [false, true, nil], owned: [*0..4, nil], founded: [*0..4, nil], revenue: (0..8).to_a }.freeze
  OUTCOMES = %i[accept refer decline].freeze

  # Derived fields move together: nobody owns a business for longer than it exists.
  VALID = ->(f) { f.owned.nil? || f.founded.nil? || f.owned <= f.founded }

  Applicant = Struct.new(*DOMAINS.keys)
  VALID_APPLICANTS = DOMAINS.values.then { |first, *rest| first.product(*rest) }.map { |v| Applicant.new(*v).freeze }.select(&VALID).freeze

  # The tests of a rule, each written the way legacy code writes it.
  CONDITIONS = {
    below: ->(value, k) { !value.nil? && value < k },
    above: ->(value, k) { !value.nil? && value > k },
    within: ->(value, k) { value && (k..k + 2).cover?(value) },
    exactly: ->(value, k) { value == k },
    thousands: ->(value, k) { value && value / 3 >= k / 3 },
    missing: ->(value, _) { value.nil? },
    listed: ->(value, k) { { STATES[k % 3] => 1 }.key?(value) },
    not_listed: ->(value, k) { ![STATES[k % 3]].include?(value) },
    yes: ->(value, _) { value },
    no: ->(value, _) { value == false }
  }.freeze
  USED_ON = { state: %i[listed not_listed], sprinklered: %i[yes no missing], owned: %i[below above within exactly thousands missing],
              founded: %i[below above within exactly missing], revenue: %i[below above within exactly thousands] }.freeze

  # A rule is [[field, test, number], ...] and an outcome. The first rule whose tests all hold decides.
  Rule = Struct.new(:tests, :outcome)

  module_function

  def decide(rules, facts)
    rules.each { |rule| return rule.outcome if rule.tests.all? { |field, test, k| CONDITIONS[test].call(facts[field], k) } }
    :accept
  end

  def disagreements(old, new) = VALID_APPLICANTS.reject { |a| decide(old, a) == decide(new, a) }

  def random(rng) = Array.new(rng.rand(1..4)) { random_rule(rng) }
  def random_rule(rng) = Rule.new(Array.new(rng.rand(1..3)) { random_test(rng) }, OUTCOMES.sample(random: rng))

  def random_test(rng)
    field = USED_ON.keys.sample(random: rng)
    [field, USED_ON[field].sample(random: rng), rng.rand(DOMAINS[field].compact.size)]
  end

  # Another way to write the same rulebook. Some of these keep every answer, some do not; which ones is for the
  # applicants to say.
  def rewritten(rules, rng)
    rules = rules.map { |r| Rule.new(r.tests.dup, r.outcome) }
    case rng.rand(6)
    when 0 then rules.map { |r| Rule.new(r.tests.shuffle(random: rng), r.outcome) }
    when 1 then rules.insert(rng.rand(rules.size + 1), rules.sample(random: rng))
    when 2 then rules << Rule.new([[:revenue, :above, 8]], :decline)
    when 3 then rules.shuffle(random: rng)
    when 4 then rules << Rule.new([random_test(rng)], :accept)
    else mutated(rules, rng)
    end
  end

  # One planted mistake of the kind people make.
  def mutated(rules, rng)
    rules = rules.map { |r| Rule.new(r.tests.map(&:dup), r.outcome) }
    rule = rules.sample(random: rng)
    test = rule.tests.sample(random: rng)
    case rng.rand(6)
    when 0 then test[2] += [-1, 1].sample(random: rng)
    when 1 then test[1] = (USED_ON[test[0]] - [test[1]]).sample(random: rng)
    when 2 then rule.outcome = (OUTCOMES - [rule.outcome]).sample(random: rng)
    when 3 then rules.delete_at(rng.rand(rules.size))
    when 4 then rule.tests.delete_at(rng.rand(rule.tests.size))
    else rules.rotate!(1)
    end
    rules
  end
end
