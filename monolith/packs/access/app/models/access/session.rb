# frozen_string_literal: true

module Access
  class Session < Record
    scope :live, -> { where(revoked_at: nil).where(expires_at: Time.current..) }
  end
end
