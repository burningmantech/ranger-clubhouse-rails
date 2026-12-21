# frozen_string_literal: true

require "test_helper"

# config/recurring.yml: which deployments run which scheduled tasks, and that
# every task it names can be scheduled. Solid Queue checks the list only when a
# server boots, and only the Production deployment gets the full list, so a
# typo there would otherwise first show as a failed production deploy.
class RecurringScheduleTest < ActiveSupport::TestCase
  include RecurringScheduleTestHelper

  HOUSEKEEPING = %w[clear_solid_queue_finished_jobs].freeze

  test "only the Production deployment runs the tasks that reach members" do
    assert_includes tasks(environment: "Production").keys, "daily_report"
    [nil, "Staging"].each { |label| assert_equal HOUSEKEEPING, tasks(environment: label).keys, label.inspect }
    # The training server reloads its copy instead, whatever its label says.
    assert_equal HOUSEKEEPING + %w[reload_training_database],
                 tasks(environment: "Production", ghd: "2026-08-25 12:00").keys
  end

  test "every Production task names a job that exists and a schedule the queue reads" do
    tasks(environment: "Production").each do |key, options|
      task = SolidQueue::RecurringTask.from_configuration(key, **options.symbolize_keys)
      assert_predicate task, :valid?, "#{key}: #{task.errors.full_messages.join(', ')}"
    end
  end

  test "geocode_pending is scheduled only in Production" do
    production_tasks = tasks(environment: "Production")
    assert_equal "GeocodePendingJob", production_tasks.dig("geocode_pending", "class")
    assert_equal "every 10 minutes", production_tasks.dig("geocode_pending", "schedule")

    assert_not_includes recurring_schedule(environment: "Production").fetch("development").keys, "geocode_pending"
    [nil, "Staging"].each do |label|
      assert_not_includes tasks(environment: label).keys, "geocode_pending", label.inspect
    end
    assert_not_includes tasks(environment: "Production", ghd: "2026-08-25 12:00").keys, "geocode_pending"
  end

  private

  def tasks(**deployment)
    recurring_schedule(**deployment).fetch("production")
  end
end
