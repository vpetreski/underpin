# frozen_string_literal: true

require "test_helper"
require "rake"

# What an operator reads at the terminal.
class SwitchTaskTest < ActiveSupport::TestCase
  include Doors

  test "somebody else holds the switch: a sentence and not a stack trace" do
    agency = make_agency
    start_service
    write_certificate
    Rails.application.load_tasks unless Rake::Task.task_defined?("switch:forward")
    ENV["OPERATOR"], ENV["OPERATOR_PASSWORD"] = "omar@#{agency.slug}.example", Agency::PASSWORD
    said = nil
    while_the_switch_is_held(agency, "larkmoor") do
      _, said = capture_io { assert_raises(SystemExit) { Rake::Task["switch:forward"].execute(Rake::TaskArguments.new(%i[agency carrier from], [agency.slug, "larkmoor", "legacy"])) } }
    end
    assert_match(/\Atry_again: .*Nothing was moved/, said)
    assert_equal "legacy", Quoting::Switch.status(agency.id, "larkmoor").state
  ensure
    %w[OPERATOR OPERATOR_PASSWORD].each { |name| ENV.delete(name) }
  end
end
