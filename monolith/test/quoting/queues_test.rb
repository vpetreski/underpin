# frozen_string_literal: true

require "test_helper"

# script/smoke shows the same with real workers and a service that hangs.
class QueuesTest < ActiveSupport::TestCase
  WORKERS = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/queue.yml")).dig("production", "workers").map { |worker| Array(worker["queues"]) }

  test "every job has a worker, and those that wait for the appetite service do nothing else" do
    Rails.application.eager_load!
    needed = [*Access::Job.descendants, SolidQueue::RecurringJob].map { |job| job.new.queue_name }.uniq
    assert_equal needed.sort, WORKERS.flatten.sort
    assert_equal [["comparison"]], WORKERS.select { |queues| queues.include?(Quoting::CompareJob.queue_name) }
    assert_equal [Quoting::CompareJob], Access::Job.descendants.select { |job| job.new.queue_name == "comparison" }
  end

  test "every job that nobody calls has a time at which it runs" do
    Rails.application.eager_load!
    lines = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/recurring.yml")).fetch("production")
    tasks = lines.map { |key, line| SolidQueue::RecurringTask.from_configuration(key, **line.symbolize_keys) }
    assert_empty tasks.reject(&:valid?).map(&:key)
    assert_equal Access::Job.descendants.select { |job| job.instance_method(:perform).arity.zero? }.map(&:name).sort, tasks.filter_map(&:class_name).sort
  end
end
