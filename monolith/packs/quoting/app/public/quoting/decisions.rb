# frozen_string_literal: true

module Quoting
  # One current decision per application and carrier: the answer and the rulebook, not the way it came.
  module Decisions
    CANARY_PERCENT = 10
    TRIES = 3

    Decision = Data.define(:id, :carrier, :answer, :rulebook, :application_version)
    Plan = Data.define(:carrier, :state, :switch_version, :rulebook, :evaluator_source)
    Result = Data.define(:answer, :rulebook, :comparison, :compared)

    class << self
      # => { "larkmoor" => Decision, ... }. Asks only for what is not decided yet. No transaction is open while the
      # service is asked, so before the answer is stored the application and the switch are looked at again. If they moved each
      # time, the last try holds both still and does without the service: nobody is turned away because of the switch.
      def ensure(tenant_id, application_id, carriers: Appetite::Fields::CARRIERS)
        carriers = carriers.map(&:to_s)
        TRIES.times do
          application, decided, plans = Access::Tenancy.within(tenant_id) { read(application_id, carriers) }
          return decided if plans.empty?

          today = day_of(application)
          results = answer_all(application, plans, today)
          Access::Tenancy.within(tenant_id) { store(application, plans, results, today) }
        end
        Access::Tenancy.within(tenant_id) { hold(application_id, carriers:) }
      end

      # The decisions as they are now, inside a transaction of the tenant, and no step of the switch until it ends. The service is
      # not asked: what is missing is decided by the legacy code. The same order of locks as in `store`.
      def hold(application_id, carriers:)
        Intake::Applications.hold_shared(application_id)
        SwitchRow.where(carrier: carriers).order(:carrier).lock("for share").load
        application, _, plans = read(application_id, carriers)
        today = day_of(application)
        store(application, plans, answer_all(application, plans, today, ask: false), today)
        read(application_id, carriers)[1]
      end

      private

      def day_of(application)
        today = Time.current.to_date
        return today unless application.effective_on < today

        raise Access::Refused.new(:conflict, :effective_date_passed, "The policy would start in the past. Change effective_on.")
      end

      def read(application_id, carriers)
        application = Intake::Applications.get(application_id)
        rows = DecisionRow.where(application_id:, application_version: application.version, carrier: carriers).order(:id).to_a
        current, old = rows.partition { |row| row.superseded_at.nil? }
        decided = current.to_h { |row| [row.carrier, to_decision(row)] }
        stepped_back = old.select { |row| row.superseded_by == "step_back" }.map(&:carrier)
        switches = SwitchRow.where(carrier: carriers).index_by(&:carrier)
        plans = (carriers - decided.keys).map { |carrier| plan(carrier, switches[carrier], stepped_back.include?(carrier)) }
        [application, decided, plans]
      end

      # An application that was decided again after a step back is decided by the legacy code, whatever the switch says.
      def plan(carrier, row, stepped_back)
        state = row && !stepped_back ? row.state : "legacy"
        Plan.new(carrier:, state:, switch_version: row&.version, rulebook: row&.rulebook || Rulebook.legacy_id, evaluator_source: row&.evaluator_source)
      end

      def answer_all(application, plans, today, ask: true)
        service_down = !ask
        plans.to_h do |plan|
          facts = Appetite::Facts.derive(application.applicant(carrier: plan.carrier, quoted_on: today))
          legacy = Answer.from(Engines.legacy.call(facts))
          asks = plan.state == "service" || (plan.state == "canary" && canary?(application.id))
          compared = asks && !service_down ? Compared.ask(legacy, plan.rulebook, plan.evaluator_source, facts) : nil
          service_down ||= compared&.failed?
          [plan.carrier, result(plan, legacy, compared)]
        end
      end

      # In the canary the service answers where both agree; where they do not, the legacy answer wins: it is the one that was
      # promised. In `service` the service answers, and the legacy code stands in only when the service does not. Its answer is
      # stored with its own rulebook, because the carrier may be at a later one. Such a later one is not compared: it is meant to
      # differ. Only its silence is told. Whoever was not asked in the canary, because it was not chosen or the service was already silent, is compared later.
      def result(plan, legacy, compared)
        answer = compared&.service if plan.state == "service" || compared&.result == "equal"
        comparison = if compared && plan.rulebook == Rulebook.legacy_id then "done"
        elsif %w[shadow canary].include?(plan.state) then "waiting"
        else "none"
        end
        Result.new(answer: answer || legacy, rulebook: answer ? plan.rulebook : Rulebook.legacy_id, comparison:, compared:)
      end

      def canary?(application_id) = Digest::SHA256.hexdigest(application_id.to_s).to_i(16) % 100 < CANARY_PERCENT

      def store(application, plans, results, today)
        return unless Intake::Applications.hold_shared(application.id).version == application.version

        plans.sort_by(&:carrier).each do |plan|
          next unless SwitchRow.lock("for share").where(carrier: plan.carrier).pick(:version) == plan.switch_version

          result = results.fetch(plan.carrier)
          id = insert(application, plan.carrier, result, today)
          next unless id

          if result.comparison == "done" then result.compared.record(id, plan.carrier, plan.rulebook, plan.evaluator_source)
          elsif result.compared&.failed? then result.compared.tell(id, plan.carrier, plan.rulebook)
          end
        end
      end

      def insert(application, carrier, result, today)
        DecisionRow.insert(
          { tenant_id: Access::Tenancy.current!, application_id: application.id, application_version: application.version, carrier:,
            outcome: result.answer.outcome, field: result.answer.field, reason: result.answer.reason, rulebook: result.rulebook,
            applicant: application.applicant(carrier:, quoted_on: today), effective_on: application.effective_on, comparison: result.comparison, created_at: Time.current },
          unique_by: :index_decisions_current, returning: :id
        ).rows.flatten.first
      end

      def to_decision(row)
        Decision.new(id: row.id, carrier: row.carrier, answer: row.answer, rulebook: row.rulebook, application_version: row.application_version)
      end
    end
  end
end
