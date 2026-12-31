# frozen_string_literal: true

# Which job answers which event. Names, so that the pack that keeps the outbox knows none of the others.
Rails.application.config.to_prepare do
  Access::Outbox.routes = {
    "quote.requested" => "Quoting::AskCarrierJob",
    "switch.stepped_back" => "Quoting::DecideAgainJob",
    "switch.moved" => "Quoting::LogMoveJob",
    "policy.bound" => "Policies::IssueJob"
  }
end
