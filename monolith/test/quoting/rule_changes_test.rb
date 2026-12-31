# frozen_string_literal: true

require "test_helper"

# After the move: from one version of the rules to the next, with a list of changed answers that a person has signed.
class RuleChangesTest < ActionDispatch::IntegrationTest
  include Doors

  setup do
    @agency = make_agency
    start_service
    switch_to(@agency, :larkmoor, :service)
    @next = write_change(2)
    service.rulebook = [rulebook, @next]
    service.rules = ->(_facts) { { outcome: :refer, field: nil, reason: :new_rule } }
  end

  test "answers may change only after a person approved for whom" do
    assert_refused(:changes_not_approved) { change }
    approve
    assert_equal @next, change.rulebook
    moved = audit(@agency, "switch.moved").last
    assert_equal [@next, @agency.actor.user_id], moved["data"].values_at("rulebook", "approved_by")
    assert_equal [:refer, @next], decide.then { |decision| [decision.answer.outcome, decision.rulebook] }
  end

  test "an approval is for one list between two rulebooks, and for one agency" do
    approve
    write_proof("changes/#{@next}.json", JSON.generate(JSON.parse(File.read(File.join(proof_root, "changes/#{@next}.json"))).merge("regions" => ["everybody => decline"])))
    assert_refused(:changes_not_approved) { change }
    other = make_agency
    assert_nil Quoting::RuleChanges.find(other.actor, @next).approved_by
  end

  test "an agent and an ended session approve nothing, nor does somebody who read another list" do
    digest = Quoting::RuleChanges.find(@agency.actor, @next).digest
    assert_refused(:agent_cannot_approve) { Quoting::RuleChanges.approve!(agent_of(@agency), @next, digest:) }
    assert_refused(:change_changed) { Quoting::RuleChanges.approve!(@agency.actor, @next, digest: "x") }
    Access::Sessions.sign_out(@agency.actor)
    assert_refused(:agent_cannot_approve) { Quoting::RuleChanges.approve!(@agency.actor, @next, digest:) }
    assert_empty audit(@agency, "rulebook.approved")
  end

  test "a proof that starts at another rulebook, a wrong hash and a missing proof do not count" do
    third = write_change(3, before: "0" * 64)
    service.rulebook = [rulebook, @next, third]
    assert_match "another_change", assert_refused(:proof_missing) { change(to: third) }.message
    assert_match "certificate_missing", assert_refused(:proof_missing) { change(to: "1" * 64) }.message
    write_proof("prover.rb", "changed")
    approve
    assert_match "prover_changed", assert_refused(:proof_missing) { change }.message
  end

  test "not before the service answers, and not with the proof of a change for the move itself" do
    assert_refused(:moved_meanwhile) { Quoting::Switch.change_rulebook!(operator(@agency), :fennimoor, from: rulebook, to: @next) }
    assert_refused(:moved_meanwhile) { change(from: "0" * 64) }
    write_certificate(rulebook: @next)
    assert_match "not_the_old_rules", assert_refused(:proof_missing) { Quoting::Switch.forward!(operator(@agency), :fennimoor, from: "legacy") }.message
  end

  test "when the service is gone the old code answers, and the answer carries the old rulebook" do
    approve
    change
    before = tally
    service.mode = :breaks
    assert_equal [:accept, rulebook], decide.then { |decision| [decision.answer.outcome, decision.rulebook] }
    assert_equal before, tally, "answers of later rules are not evidence about the old ones"
  end

  test "one step back leads to the old rules" do
    approve
    change
    back = Quoting::Switch.back!(operator(@agency), :larkmoor, from: "service")
    assert_equal ["canary", rulebook], [back.state, back.rulebook]
  end

  test "the person reads the list on a page and approves it there" do
    sign_in(@agency)
    get "/rulebooks/#{@next}"
    assert_select "td", "accept"
    assert_select "td", "quoted_on: 2026-12-31, state: NY"
    assert_select "li", "state: NY => accept becomes refer"
    fields = css_select("form[action$='/approval'] input[type=hidden]").to_h { |input| [input["name"], input["value"]] }
    post "/rulebooks/#{@next}/approval", params: fields
    follow_redirect!
    assert_select "strong", "Approved"
    assert_equal @next, change.rulebook
    get "/rulebooks/..%2Fcertificate"
    assert_response :not_found
  end

  private

  def approve = Quoting::RuleChanges.approve!(@agency.actor, @next, digest: Quoting::RuleChanges.find(@agency.actor, @next).digest)
  def change(from: rulebook, to: @next) = Quoting::Switch.change_rulebook!(operator(@agency), :larkmoor, from:, to:)
  def decide = Quoting::Decisions.ensure(@agency.id, make_application(@agency).id, carriers: ["larkmoor"]).fetch("larkmoor")
  def tally = within(@agency) { Quoting::ShadowTally.read(carrier: "larkmoor", rulebook:, evaluator_source: "e" * 64) }
end
