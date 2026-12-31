# frozen_string_literal: true

ENV["RAILS_ENV"] = "test"
# For the test in which 50 transactions are open at once.
ENV["DATABASE_POOL"] ||= "60"
require_relative "../config/environment"
require "rails/test_help"
Dir[File.join(__dir__, "support/*.rb")].each { |file| require file }

# Every test makes agencies of its own and nothing is rolled back: the tests see real commits, as the program does, and
# all workers can share one database because nobody sees the rows of another agency. That is the wall, at work.
class ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include Agency
  include StandIns

  self.use_transactional_tests = false
  parallelize(workers: Integer(ENV.fetch("TEST_WORKERS", 6)), with: :processes, threshold: 1, parallelize_databases: false)

  setup { use_stand_ins }
  teardown { reset_stand_ins }
end
