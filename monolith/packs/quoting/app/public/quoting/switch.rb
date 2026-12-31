# frozen_string_literal: true

module Quoting
  # Who answers for one tenant and one carrier: the legacy code or the service. One step at a time. Forward only while
  # the proof holds and, from `shadow` on, the traffic agrees; back always.
  module Switch
    STATES = %w[legacy shadow canary service].freeze
    LIMIT = 0.001
    ALPHA = 0.05

    Status = Data.define(:carrier, :state, :version, :rulebook, :requests, :mismatches, :bound, :bound_holds)

    class << self
      def status(tenant_id, carrier)
        carrier = known(carrier)
        Access::Tenancy.within(tenant_id) do
          row = SwitchRow.find_by(carrier:)
          rulebook = row&.rulebook || Rulebook.current_id
          tally = ShadowTally.read(carrier:, rulebook:)
          bound = upper(tally)
          Status.new(carrier:, state: row&.state || "legacy", version: row&.version || 0, rulebook:, **tally, bound:, bound_holds: bound <= LIMIT)
        end
      end

      # `from` is the state the operator saw. Two people who press at once move one step, not two.
      def forward!(operator, carrier, from:)
        carrier = known(carrier)
        claimed = Certificate.read
        running = running_evaluator(claimed.rulebook)
        Access::Tenancy.within(operator.tenant_id) do
          row = hold(carrier, from)
          to = STATES[STATES.index(row.state) + 1] || refuse!(:at_the_end, "The service already answers.")
          certificate = Certificate.read
          problems = certificate.problems(running:)
          refuse!(:proof_missing, "No proof for what is running: #{problems.join(", ")}.") if problems.any?
          check_bound!(carrier, certificate.rulebook) unless row.state == "legacy"

          move(operator, row, to, rulebook: certificate.rulebook, evaluator_source: certificate.evaluator_source)
        end
      end

      # Asks for no proof and no service. Everything that has no quote yet is decided again by the legacy code.
      def back!(operator, carrier, from:)
        carrier = known(carrier)
        Access::Tenancy.within(operator.tenant_id) do
          row = hold(carrier, from)
          refuse!(:at_the_start, "The legacy code already answers.") if row.state == "legacy"

          DecisionRow.current.where(carrier:, quoted_at: nil).update_all(superseded_at: Time.current, superseded_by: "step_back")
          Access::Outbox.add("switch.stepped_back", carrier:)
          move(operator, row, STATES[STATES.index(row.state) - 1])
        end
      end

      private

      def hold(carrier, from)
        SwitchRow.insert({ carrier:, tenant_id: Access::Tenancy.current! }, unique_by: %i[tenant_id carrier])
        row = SwitchRow.lock.find_by!(carrier:)
        refuse!(:moved_meanwhile, "The switch is at #{row.state}.") unless row.state == from.to_s
        row
      end

      def move(operator, row, to, **pinned)
        before = row.state
        row.update!(state: to, version: row.version + 1, **pinned)
        Access::Audit.append(operator, "switch.moved", subject: "switch/#{row.carrier}", from: before, to:, rulebook: row.rulebook)
        status(operator.tenant_id, row.carrier)
      end

      def check_bound!(carrier, rulebook)
        tally = ShadowTally.read(carrier:, rulebook:)
        bound = upper(tally)
        return if bound <= LIMIT

        refuse!(:bound_too_high, format("Up to %.3f %% of the requests could differ, after %d requests and %d mismatches.", bound * 100, *tally.values))
      end

      def upper(tally) = Engines.bound.call(**tally, alpha: ALPHA)

      # The service says itself which evaluator it runs, in a real answer for the proved rulebook.
      def running_evaluator(rulebook)
        return if rulebook.nil?

        day = Date.new(2027, 1, 1)
        facts = Appetite::Facts.derive(carrier: :dunmarrow, line: :gl, state: :CA, class_code: "unknown", kind: :new_business, quoted_on: day, effective_on: day)
        Engines.service.decide(rulebook:, facts:).last
      rescue AppetiteClient::Failed
        nil
      end

      def known(carrier)
        Appetite::Fields::CARRIERS.map(&:to_s).find { |name| name == carrier.to_s } ||
          raise(Access::Refused.new(:not_found, :carrier_unknown, "There is no such carrier."))
      end

      def refuse!(code, message) = raise(Access::Refused.new(:conflict, code, message))
    end
  end
end
