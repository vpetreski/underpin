# frozen_string_literal: true

module Intake
  class Submission < Access::Record
    self.table_name = "applications"
  end
end
