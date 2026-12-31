# frozen_string_literal: true

require_relative "support"

# The old method and version 1 of the service on many random applicants. A sample, not a proof: the proof is the
# prover's work. This one needs no prover, and it goes through the dates.
class EqualityTest < Minitest::Test
  COUNT = Integer(ENV.fetch("APPLICANTS", "200000"))
  SEED = Integer(ENV.fetch("APPLICANT_SEED", "20261231"))

  def test_version_1_answers_like_the_old_method
    service = AppetiteSupport.evaluator(1)
    applicants = Applicants.new(SEED)
    seen = Hash.new(0)
    COUNT.times do |number|
      applicant = applicants.next
      facts = Appetite::Facts.derive(applicant)
      old = Appetite::Legacy.decide(facts)
      new = service.decide(facts)
      flunk "applicant #{number}: #{old} and #{new} for #{AppetiteSupport.show(applicant)}" unless old == new

      seen[[facts.carrier, *old.values]] += 1
    end

    # A comparison that never reaches a rule says nothing about it.
    rare = every_answer.reject { |answer| seen[answer] >= [COUNT / 20_000, 1].max }
    assert_empty rare, "answers the sample hardly reached"
    puts "#{COUNT} applicants, seed #{SEED}: 0 differences, #{seen.size} different answers reached"
  end

  private

  def every_answer
    book = AppetiteSupport.rulebook(1)
    Appetite::Fields::CARRIERS.flat_map { |carrier| book.rules_for(carrier).map { |rule| [carrier, *rule.answer.values] } }.uniq
  end
end
