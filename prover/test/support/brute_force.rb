require_relative "helper"
require_relative "rulebooks"

module BruteForce
  include ProverHelpers

  SCHEMA = Underpin::Schema.define do
    enum :state, Rulebooks::STATES
    boolean :sprinklered, missing: true
    integer :owned, 0..4, missing: true
    integer :founded, 0..4, missing: true
    integer :revenue, 0..8
    valid(&Rulebooks::VALID)
  end

  def diagram(rules) = Diagram.from(Trace.run(SCHEMA) { |f| Rulebooks.decide(rules, f) })

  # The verdict, the smallest witness and the exact set of changed applicants, all against the count of heads.
  # Returns whether the two rulebooks agree.
  def check_against_everybody(old, new)
    result = Compare.call(diagram(old), diagram(new))
    different = Rulebooks.disagreements(old, new)
    assert_equal different.empty?, result.equal?, [old, new].inspect
    # The applicants are listed in the order of the schema, so the first one is the smallest.
    different.empty? ? assert_nil(result.witness) : assert_equal(different.first.to_h, result.witness.facts, [old, new].inspect)
    covered = Rulebooks::VALID_APPLICANTS.select { |a| (facts = a.to_h) && result.regions.any? { |r| r.cover?(facts) } }
    assert_equal different, covered, [old, new].inspect
    result.regions.each do |region|
      assert_equal [region.old, region.new], [old, new].map { |rules| Rulebooks.decide(rules, Rulebooks::Applicant.new(**region.witness.facts)) }
    end
    different.empty?
  end
end
