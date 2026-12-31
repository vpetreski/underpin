# frozen_string_literal: true

module Quoting
  # Every minute, for every tenant and carrier, also when nothing happens: this is the line whose absence is an alarm.
  class LogPositionsJob < Access::Job
    def perform
      proofs = Hash.new { |known, pinned| known[pinned] = Certificate.holds_for?(*pinned) }
      Access::Tenancy.each_tenant_id do |tenant_id|
        rows = Access::Tenancy.within(tenant_id) { SwitchRow.all.index_by(&:carrier) }
        Appetite::Fields::CARRIERS.map(&:to_s).each { |carrier| log(tenant_id, carrier, rows[carrier], proofs) }
      end
    end

    private

    # The legacy code needs no proof, so there `proved` is null.
    def log(tenant_id, carrier, row, proofs)
      position = row&.state || "legacy"
      proved = proofs[[row.rulebook, row.evaluator_source]] unless position == "legacy"
      Events.write("switch.position", tenant: tenant_id, carrier:, position:, rulebook: row&.rulebook || Rulebook.legacy_id, proved:)
    end
  end
end
