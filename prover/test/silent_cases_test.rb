require_relative "support/helper"

# Ruby answers some questions about an object without asking it. Each of these constructs is either traced right for
# every applicant or refused, in this process and in the isolated one.
class SilentCasesTest < Minitest::Test
  DOMAINS = { x: [*0..9, nil], y: (0..9).to_a, state: %i[ca tx ny], code: %w[CA TX NY], flag: [true, false, nil] }.freeze
  SCHEMA = Underpin::Schema.define do
    integer :x, 0..9, missing: true
    integer :y, 0..9
    enum :state, %i[ca tx ny]
    enum :code, %w[CA TX NY]
    boolean :flag, missing: true
  end

  # Finite fields and missing values come out as real Ruby values, so all of this has to be right, never refused.
  RIGHT = {
    "if x" => ->(f) { f.x ? 1 : 2 },
    "if flag" => ->(f) { f.flag ? 1 : 2 },
    "unless flag" => ->(f) { (unless f.flag then 1 end) },
    "x && 1" => ->(f) { f.x && 1 },
    "flag || 1" => ->(f) { f.flag || 1 },
    "x ||= default" => ->(f) { v = f.x; v ||= 4; v == 4 },
    "!flag" => ->(f) { !f.flag },
    "x == 5" => ->(f) { f.x == 5 },
    "x != 5" => ->(f) { f.x != 5 },
    "5 == x" => ->(f) { 5 == f.x },
    "'CA' == code" => ->(f) { "CA" == f.code },
    ":ca == state" => ->(f) { :ca == f.state },
    ":ca == x" => ->(f) { :ca == f.x },
    "nil == x" => ->(f) { nil == f.x },
    "true == flag" => ->(f) { true == f.flag },
    "[1] == [x]" => ->(f) { [1] == [f.x] },
    "case when :ca" => ->(f) { case f.state when :ca then :hit else :miss end },
    "case when :ca, :tx" => ->(f) { case f.state when :ca, :tx then :hit else :miss end },
    "case when 5" => ->(f) { case f.x when 5 then :hit else :miss end },
    "case when 1, 2, 3" => ->(f) { case f.x when 1, 2, 3 then :hit else :miss end },
    "case when nil" => ->(f) { case f.x when nil then :hit else :miss end },
    "case when true" => ->(f) { case f.flag when true then :yes when nil then :blank else :no end },
    "case when Symbol" => ->(f) { case f.state when Symbol then :hit else :miss end },
    "case in :ca" => ->(f) { case f.state; in :ca then :hit else :miss end },
    "case in nil" => ->(f) { case f.x; in nil then :hit else :miss end },
    "case when 1..5" => ->(f) { case f.y when 1..5 then :hit else :miss end },
    "[:ca, :tx].include?" => ->(f) { [:ca, :tx].include?(f.state) },
    "%w[CA TX].include?" => ->(f) { %w[CA TX].include?(f.code) },
    "[5, nil].include?(x)" => ->(f) { [5, nil].include?(f.x) },
    "[..] & [state]" => ->(f) { [:ca, :tx] & [f.state] },
    "[..] - [state]" => ->(f) { [:ca, :tx] - [f.state] },
    "intersect?([state])" => ->(f) { [:ca, :tx].intersect?([f.state]) },
    "Set.include?(state)" => ->(f) { Set[:ca, :tx].include?(f.state) },
    "{..}[state]" => ->(f) { { ca: 1, tx: 2 }[f.state] },
    "identity hash [state]" => ->(f) { { ca: 1 }.compare_by_identity[f.state] },
    "eql?(state)" => ->(f) { :ca.eql?(f.state) },
    "equal?(state)" => ->(f) { :ca.equal?(f.state) },
    "{}.key?(x)" => ->(f) { {}.key?(f.y) },
    "x.nil?" => ->(f) { f.x.nil? },
    "x&.between?" => ->(f) { f.x&.between?(1, 3) },
    "[x].compact.size" => ->(f) { [f.x].compact.size },
    "[x].any?" => ->(f) { [[f.x].any?, [f.x].all?, [f.x].none?] },
    "[nil, x].find" => ->(f) { [nil, f.x].find { _1 } ? :found : nil },
    "/re/ on code" => ->(f) { f.code.match?(/A/) },
    "code.start_with?" => ->(f) { f.code.start_with?("C") }
  }.freeze

  # The number comes from data, so no literal in this file gives it away to the replay: only a guard can refuse.
  SEVEN = "7".to_i
  BY_IDENTITY = { SEVEN => 1 }.compare_by_identity.freeze
  # Ruby does not ask a symbolic integer here. The isolated process has guards for it.
  REFUSED = {
    "case when Integer" => ->(f) { case f.y when Integer then :hit else :miss end },
    "case in Integer" => ->(f) { case f.y; in Integer then :hit else :miss end },
    "eql?" => ->(f) { SEVEN.eql?(f.y) },
    "equal?" => ->(f) { SEVEN.equal?(f.y) },
    "[7] & [y]" => ->(f) { ([SEVEN] & [f.y]).size },
    "[7] | [y]" => ->(f) { ([SEVEN] | [f.y]).size },
    "[7] - [y]" => ->(f) { ([SEVEN] - [f.y]).size },
    "difference" => ->(f) { [SEVEN].difference([f.y]).size },
    "intersection" => ->(f) { [SEVEN].intersection([f.y]).size },
    "intersect?" => ->(f) { [SEVEN].intersect?([f.y]) },
    "[[7]] - [[y]]" => ->(f) { ([[SEVEN]] - [[f.y]]).size },
    "[7].eql?([y])" => ->(f) { [SEVEN].eql?([f.y]) },
    "{a: 7}.eql?" => ->(f) { { a: SEVEN }.eql?({ a: f.y }) },
    "identity hash" => ->(f) { BY_IDENTITY[f.y] },
    "identity hash key?" => ->(f) { BY_IDENTITY.key?(f.y) },
    "identity set" => ->(f) { Set[SEVEN].compare_by_identity.include?(f.y) },
    "7.gcd(y)" => ->(f) { SEVEN.gcd(f.y) == 1 },
    "7.gcd(y) rescued" => ->(f) { SEVEN.gcd(f.y) rescue 0 },
    "{7 => 1}[y]" => ->(f) { { SEVEN => 1 }[f.y] },
    "Set[7].include?" => ->(f) { Set[SEVEN].include?(f.y) },
    "[7, y].uniq" => ->(f) { [SEVEN, f.y].uniq.size },
    "'%s' % y" => ->(f) { "%s" % f.y },
    "Array(y)" => ->(f) { Array(f.y).size },
    "Integer(y)" => ->(f) { Integer(f.y) > 3 },
    "[..][y]" => ->(f) { [1, 2, 3][f.y] },
    "'a' < y" => ->(f) { "a" < f.y },
    "/re/.match?(y)" => ->(f) { /7/.match?(f.y) }
  }.freeze

  RIGHT.each do |name, method|
    define_method("test_right_#{name}") { assert_traced_right(SCHEMA, domains_of(method), &method) }
    define_method("test_right_isolated_#{name}") { assert_traced_right(SCHEMA, domains_of(method), by: Isolated, &method) }
  end

  REFUSED.each do |name, method|
    define_method("test_refused_isolated_#{name}") { assert_refused(SCHEMA, by: Isolated, field: :y, &method) }
  end

  # Without the guards, the replay finds a silent answer when it is given the number that matters.
  %w[eql? equal? [7]\ &\ [y] [7]\ -\ [y] intersect? identity\ hash case\ when\ Integer].each do |name|
    define_method("test_replay_finds_#{name}") { assert_refused(SCHEMA, operation: :replay, literals: [SEVEN], &REFUSED.fetch(name)) }
  end

  private

  # Every value of the fields the method reads, one of the others.
  def domains_of(method)
    read = []
    probe = Object.new
    DOMAINS.each { |name, values| probe.define_singleton_method(name) { read << name; values.first } }
    method.call(probe)
    DOMAINS.to_h { |name, values| [name, read.include?(name) ? values : values.first(1)] }
  end
end
