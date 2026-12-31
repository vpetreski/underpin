# frozen_string_literal: true

module Policies
  # Bound: cover exists, on a binder. Issued: the carrier's policy is written, some time later.
  Policy = Data.define(:id, :application_id, :quote_id, :carrier, :premium, :cover_limit, :deductible, :effective_on, :status, :binder_number,
                       :policy_number, :bound_by, :bound_at, :issued_at) do
    def self.of(row) = new(**members.to_h { |name| [name, row[name]] })
  end
end
