# frozen_string_literal: true

module Quoting
  Quote = Data.define(:id, :application_id, :application_version, :carrier, :line, :state, :status, :premium, :cover_limit, :deductible,
                      :version, :outcome, :reason, :rulebook, :effective_on, :expires_at)
end
