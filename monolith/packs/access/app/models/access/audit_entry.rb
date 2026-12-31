# frozen_string_literal: true

module Access
  class AuditEntry < Record
    has_one :seal, class_name: "Access::AuditSeal", foreign_key: :entry_id
  end
end
