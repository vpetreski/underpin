# frozen_string_literal: true

module Access
  # Base of every job. A job names its tenant and carries ids only.
  class Job < ActiveJob::Base
    # The database was busy, cut the query or the connection off, or is not back yet. Every job may run twice, so it is tried again.
    retry_on ActiveRecord::Deadlocked, ActiveRecord::LockWaitTimeout, ActiveRecord::QueryAborted, ActiveRecord::ConnectionNotEstablished,
             wait: :polynomially_longer, attempts: 5
  end
end
