# frozen_string_literal: true

module Access
  # Base of every job. A job names its tenant and carries ids only.
  class Job < ActiveJob::Base
    retry_on ActiveRecord::Deadlocked, ActiveRecord::LockWaitTimeout, wait: :polynomially_longer, attempts: 5
  end
end
