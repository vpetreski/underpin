# frozen_string_literal: true

module Access
  class User < Record
    has_secure_password
  end
end
