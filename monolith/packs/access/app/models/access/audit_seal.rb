# frozen_string_literal: true

module Access
  class AuditSeal < Record
    belongs_to :entry, class_name: "Access::AuditEntry"
  end
end
