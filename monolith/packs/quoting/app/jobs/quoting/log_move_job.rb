# frozen_string_literal: true

module Quoting
  # Comes through the outbox, so only a step that was committed is logged. The command that moved the switch cannot do it:
  # what it prints goes to the operator's terminal and not to the log of a container.
  class LogMoveJob < Access::Job
    def perform(tenant_id, payload) = Events.write("switch.moved", tenant: tenant_id, **payload.symbolize_keys)
  end
end
