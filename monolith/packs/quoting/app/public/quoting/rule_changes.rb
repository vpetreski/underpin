# frozen_string_literal: true

module Quoting
  # A new version of the rules changes answers on purpose. The proof lists for whom; a person reads the list and signs
  # it. The signature is an entry in the audit, for exactly this list between exactly these two rulebooks.
  module RuleChanges
    APPROVED = "rulebook.approved"
    Change = Data.define(:before, :rulebook, :equal, :summary, :regions, :digest, :approved_by)

    class << self
      def find(actor, rulebook)
        certificate = Certificate.of_change(rulebook)
        raise Access::Refused.new(:not_found, :change_unknown, "There is no proof for such a change.") if certificate.missing? || certificate.rulebook != rulebook

        Access::Tenancy.within(actor.tenant_id) do
          Change.new(before: certificate.before, rulebook:, equal: certificate.equal?, summary: Array(certificate.summary), regions: Array(certificate.regions), digest: certificate.changes_digest,
                     approved_by: approved_by(certificate.changes_digest))
        end
      end

      # `digest` is what the person had on the screen.
      def approve!(actor, rulebook, digest:)
        raise Access::Refused.new(:forbidden, :agent_cannot_approve, "A person has to approve this.") if actor.agent? || !Access::Sessions.live?(actor)
        change = find(actor, rulebook)
        raise Access::Refused.new(:conflict, :change_changed, "The list is not the one you read. Read it again.") unless change.digest == digest

        Access::Tenancy.within(actor.tenant_id) do
          Access::Audit.append(actor, APPROVED, subject: "rulebook/#{rulebook}", before: change.before, digest:) unless change.approved_by
        end
        find(actor, rulebook)
      end

      # Inside a transaction of the tenant. => the id of the person, or nil
      def approved_by(digest)
        Access::Audit.entries(action: APPROVED).find { |entry| entry["act"].nil? && entry["sub"] && entry.dig("data", "digest") == digest }&.fetch("sub")
      end
    end
  end
end
