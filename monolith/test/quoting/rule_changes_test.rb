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
    assert_equal [@next, approver(@agency).user_id], moved["data"].values_at("rulebook", "approved_by")
    assert_equal operator(@agency).user_id, moved["sub"]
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
    rosa = approver(@agency)
    assert_refused(:agent_cannot_approve) { Quoting::RuleChanges.approve!(rosa.with(agent: @agency.client_id), @next, digest:) }
    assert_refused(:change_changed) { Quoting::RuleChanges.approve!(rosa, @next, digest: "x") }
    Access::Sessions.sign_out(rosa)
    assert_refused(:agent_cannot_approve) { Quoting::RuleChanges.approve!(rosa, @next, digest:) }
    assert_empty audit(@agency, "rulebook.approved")
    assert_equal %w[agent_cannot_approve change_changed agent_cannot_approve], refusals("rulebook.approve")
  end

  test "only a rules approver approves, and it is written down who else tried" do
    digest = Quoting::RuleChanges.find(@agency.actor, @next).digest
    [@agency.actor, operator(@agency)].each { |person| assert_refused(:role_missing) { Quoting::RuleChanges.approve!(person, @next, digest:) } }
    assert_empty audit(@agency, "rulebook.approved")
    assert_equal [@agency.actor.user_id, operator(@agency).user_id], audit(@agency, "rulebook.approve.refused").map { |entry| entry["sub"] }
  end

  test "one person with both roles cannot do both for the same list" do
    olga = both_roles(@agency)
    approve(olga)
    assert_refused(:second_person_needed) { change(as: olga) }
    assert_equal ["second_person_needed"], refusals("switch.move")
    approve
    assert_equal @next, change(as: olga).rulebook
    assert_equal approver(@agency).user_id, audit(@agency, "switch.moved").last.dig("data", "approved_by")
  end

  test "whoever approved with both roles needs another operator" do
    approve(both_roles(@agency))
    assert_equal @next, change.rulebook
  end

  test "the words that were read are signed as well as the list" do
    approve
    path = "changes/#{@next}.json"
    claims = JSON.parse(File.read(File.join(proof_root, path)))
    write_proof(path, JSON.generate(claims.merge("summary" => [claims["summary"].first.merge("to" => "decline")])))
    assert_refused(:changes_not_approved) { change }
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

  # The list compares the rules with the same evaluator on both sides. Somebody who stands at a limit where two evaluators
  # differ is on no list.
  test "a list that was made with another evaluator than the route's own changes nothing" do
    service.evaluator_source = "f" * 64
    write_change_again(evaluator_source: "f" * 64)
    approve
    assert_refused(:another_evaluator) { change }
    assert_equal ["another_evaluator"], refusals("switch.move")
    assert_equal [rulebook, "e" * 64], within(@agency) { Quoting::SwitchRow.find_by!(carrier: "larkmoor").then { |row| [row.rulebook, row.evaluator_source] } }

    # The way there: the proof of the move for the new evaluator, down to where it is pinned anew, and its own traffic.
    write_certificate(evaluator_source: "f" * 64)
    %w[service canary shadow].each { |state| Quoting::Switch.back!(operator(@agency), :larkmoor, from: state) }
    Quoting::Switch.forward!(operator(@agency), :larkmoor, from: "legacy")
    assert_refused(:bound_too_high) { Quoting::Switch.forward!(operator(@agency), :larkmoor, from: "shadow") }
    add_evidence(@agency, :larkmoor, evaluator_source: "f" * 64)
    %w[shadow canary].each { |state| Quoting::Switch.forward!(operator(@agency), :larkmoor, from: state) }
    assert_equal @next, change.rulebook
  end

  test "a difference that is known stops the change of the rules too, because nothing is compared afterwards" do
    approve
    3.times { write_comparison(@agency, :larkmoor, "different") }
    assert_refused(:bound_too_high) { change }
    assert_equal ["bound_too_high"], refusals("switch.move")
    assert_equal rulebook, within(@agency) { Quoting::SwitchRow.find_by!(carrier: "larkmoor").rulebook }
  end

  test "a silence does not stop a change of the rules" do
    approve
    write_comparison(@agency, :larkmoor, "failed")
    assert_equal @next, change.rulebook
    assert_equal 0, tally[:answered_in_a_row]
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
    token = csrf("/rulebooks/#{@next}")
    assert_select "form[action$='/approval']", 0
    post "/rulebooks/#{@next}/approval", params: { digest: Quoting::RuleChanges.find(@agency.actor, @next).digest, authenticity_token: token }
    assert_response :forbidden
    delete "/sign_out", headers: { "X-CSRF-Token" => csrf("/") }

    sign_in(@agency, email: "rosa@#{@agency.slug}.example")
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

  def approve(person = approver(@agency)) = Quoting::RuleChanges.approve!(person, @next, digest: Quoting::RuleChanges.find(person, @next).digest)
  def change(from: rulebook, to: @next, as: operator(@agency)) = Quoting::Switch.change_rulebook!(as, :larkmoor, from:, to:)
  def write_change_again(**claims)
    path = "changes/#{@next}.json"
    write_proof(path, JSON.generate(JSON.parse(File.read(File.join(proof_root, path))).merge(claims.transform_keys(&:to_s))))
  end

  def refusals(action) = audit(@agency, "#{action}.refused").map { |entry| entry.dig("data", "code") }
  def decide = Quoting::Decisions.ensure(@agency.id, make_application(@agency).id, carriers: ["larkmoor"]).fetch("larkmoor")
  def tally = counted(@agency)
end
