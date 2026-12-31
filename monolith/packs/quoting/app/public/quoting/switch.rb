# frozen_string_literal: true

module Quoting
  # Who answers for one tenant and one carrier: the legacy code or the service. One step at a time. Forward only while
  # the proof holds and, from `shadow` on, the traffic agrees; back always. A person with the role `operator` moves it.
  module Switch
    STATES = %w[legacy shadow canary service].freeze
    LIMIT = 0.001
    ANSWERED_IN_A_ROW = 1_000
    ALPHA = 0.05
    ASKED = 3

    Status = Data.define(:carrier, :state, :version, :rulebook, :requests, :mismatches, :bound, :bound_holds, :answered_in_a_row, :answers_in_time)

    class << self
      def status(tenant_id, carrier)
        carrier = known(carrier)
        Access::Tenancy.within(tenant_id) do
          row = SwitchRow.find_by(carrier:)
          rulebook = row&.rulebook || Rulebook.legacy_id
          tally = ShadowTally.read(carrier:, rulebook:, evaluator_source: row&.evaluator_source)
          bound = upper(tally)
          Status.new(carrier:, state: row&.state || "legacy", version: row&.version || 0, rulebook:, **tally, bound:, bound_holds: bound <= LIMIT,
                     answers_in_time: tally[:answered_in_a_row] >= ANSWERED_IN_A_ROW)
        end
      end

      # `from` is the state the operator saw. Two people who press at once move one step, not two. What was compared and not
      # counted yet, for whatever agency, is counted first, so that a difference that is already known stops the step. A request
      # of this agency may still hold the switch with a difference that nobody else can see; `hold` waits until it has ended,
      # so this agency is counted once more then. A request of another agency that ends in this moment is not seen.
      def forward!(operator, carrier, from:)
        carrier = known(carrier)
        running, silence = running_evaluator(Certificate.of_the_move.rulebook)
        Counting.call unless from.to_s == "legacy"
        attempt(operator, carrier) do
          row = hold(carrier, from)
          to = STATES[STATES.index(row.state) + 1] || refuse!(:at_the_end, "The service already answers.")
          certificate = Certificate.of_the_move
          problems = certificate.problems(running:)
          problems << :not_equal unless certificate.equal?
          problems << :not_the_old_rules unless certificate.rulebook == Rulebook.legacy_id
          check_proof!(problems, running, silence)
          check_traffic!(carrier, certificate) unless row.state == "legacy"

          move(operator, row, to, rulebook: certificate.rulebook, evaluator_source: certificate.evaluator_source)
        end
      end

      # From one version of the rules to another, once the service answers. `from` is the rulebook the operator saw. Answers
      # may change here, but only for the applicants on a list that another person has approved. The list was made with one
      # evaluator on both sides, so it is silent about what another evaluator would change. A route gets another evaluator
      # with a step forward, with the proof of the move and with its own traffic. From here on nothing is compared any more, so
      # what the traffic said about this evaluator until now has to be good. A silence does not count: nobody got a wrong answer.
      def change_rulebook!(operator, carrier, from:, to:)
        carrier = known(carrier)
        running, silence = running_evaluator(Certificate.of_change(to).rulebook)
        Counting.call
        attempt(operator, carrier) do
          row = hold(carrier, "service")
          refuse!(:moved_meanwhile, "The rulebook is #{row.rulebook}.") unless row.rulebook == from

          certificate = Certificate.of_change(to)
          problems = certificate.problems(running:)
          problems << :another_change unless certificate.before == from && certificate.rulebook == to
          check_proof!(problems, running, silence)
          refuse!(:another_evaluator, "The list was made with another evaluator than the one this route was moved to. Go back to legacy and climb again first.") unless row.evaluator_source == certificate.evaluator_source

          check_answers!(carrier, Rulebook.legacy_id, row.evaluator_source)
          approvers = RuleChanges.approvers(certificate.changes_digest)
          others = approvers - [operator.user_id]
          refuse!(:changes_not_approved, "Nobody has approved whose answers change.") unless certificate.equal? || approvers.any?
          refuse!(:second_person_needed, "You approved this list. Somebody else has to approve it or to move the switch.") unless certificate.equal? || others.any?

          move(operator, row, "service", approved_by: others.first, rulebook: to, evaluator_source: certificate.evaluator_source)
        end
      end

      # Asks for no proof and no service. What is still open is decided again by the legacy code; what is over stays as it is, so
      # that a step back takes no longer after years than on the first day. The steps below `service` compare with that code, so
      # they know its rulebook only.
      def back!(operator, carrier, from:)
        carrier = known(carrier)
        attempt(operator, carrier) do
          row = hold(carrier, from)
          refuse!(:at_the_start, "The legacy code already answers.") if row.state == "legacy"

          # Half a way back would be worse than a slow one. Requests of this agency for this carrier wait meanwhile.
          Access::Record.lease_connection.execute("set local statement_timeout = 0")
          DecisionRow.still_open.where(carrier:).update_all(superseded_at: Time.current, superseded_by: "step_back")
          Access::Outbox.add("switch.stepped_back", carrier:)
          move(operator, row, STATES[STATES.index(row.state) - 1], rulebook: Rulebook.legacy_id)
        end
      end

      private

      # Who asks is looked at in the transaction that makes the step, and a refusal leaves a trace as a step does.
      def attempt(operator, carrier)
        Access::Tenancy.within(operator.tenant_id) do
          Access::Roles.require!(operator, Access::Roles::OPERATOR)
          yield
        end
      rescue Access::Refused => e
        Access::Audit.refused(operator, "switch.move", e.code, subject: "switch/#{carrier}")
        raise
      end

      def hold(carrier, from)
        SwitchRow.insert({ carrier:, tenant_id: Access::Tenancy.current! }, unique_by: %i[tenant_id carrier])
        row = SwitchRow.lock.find_by!(carrier:)
        refuse!(:moved_meanwhile, "The switch is at #{row.state}.") unless row.state == from.to_s
        row
      end

      # No answer is not another evaluator, and the operator has to look somewhere else.
      def check_proof!(problems, running, silence)
        problems -= [:evaluator_source_changed] if running.nil?
        refuse!(:proof_missing, "No proof for what is running: #{problems.join(", ")}.") if problems.any?
        refuse!(:service_silent, "The appetite service did not say which evaluator it runs, asked #{ASKED} times: #{silence}.") if running.nil?
      end

      def move(operator, row, to, approved_by: nil, **pinned)
        before = row.state
        row.update!(state: to, version: row.version + 1, **pinned)
        Access::Audit.append(operator, "switch.moved", subject: "switch/#{row.carrier}", from: before, to:, rulebook: row.rulebook, approved_by:)
        Access::Outbox.add("switch.moved", carrier: row.carrier, from: before, to:, direction: STATES.index(to) < STATES.index(before) ? "back" : "forward", rulebook: row.rulebook)
        status(operator.tenant_id, row.carrier)
      end

      # Only what this evaluator answered for this rulebook counts. A new one starts at zero. Its answers have to be right, and
      # it has to answer.
      def check_traffic!(carrier, certificate)
        in_a_row = check_answers!(carrier, certificate.rulebook, certificate.evaluator_source)[:answered_in_a_row]
        refuse!(:too_silent, "The service answered the last #{in_a_row} requests in time. It has to be #{ANSWERED_IN_A_ROW} in a row.") if in_a_row < ANSWERED_IN_A_ROW
      end

      def check_answers!(carrier, rulebook, evaluator_source)
        Counting.of(Access::Tenancy.current!)
        tally = ShadowTally.read(carrier:, rulebook:, evaluator_source:)
        bound = upper(tally)
        refuse!(:bound_too_high, "Up to #{format("%.3f", bound * 100)} % of the answers could differ, after #{tally[:requests]} answers and #{tally[:mismatches]} mismatches.") if bound > LIMIT
        tally
      end

      def upper(tally) = Engines.bound.call(**tally.slice(:requests, :mismatches), alpha: ALPHA)

      # The service says itself which evaluator it runs, in a real answer for the proved rulebook. An applicant waits half a
      # second for it; an operator has time to ask again. => the evaluator, or nil and why
      def running_evaluator(rulebook)
        return if rulebook.nil?

        day = Date.new(2027, 1, 1)
        facts = Appetite::Facts.derive(carrier: :dunmarrow, line: :gl, state: :CA, class_code: "unknown", kind: :new_business, quoted_on: day, effective_on: day)
        tries = 0
        begin
          Engines.service.decide(rulebook:, facts:).last || [nil, "its answer names none"]
        rescue AppetiteClient::Failed => e
          (tries += 1) < ASKED ? retry : [nil, e.message]
        end
      end

      def known(carrier)
        Appetite::Fields::CARRIERS.map(&:to_s).find { |name| name == carrier.to_s } ||
          raise(Access::Refused.new(:not_found, :carrier_unknown, "There is no such carrier."))
      end

      def refuse!(code, message) = raise(Access::Refused.new(:conflict, code, message))
    end
  end
end
