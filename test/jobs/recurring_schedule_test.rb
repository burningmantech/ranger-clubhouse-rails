# frozen_string_literal: true

require "test_helper"
require "fugit"

# config/recurring.yml: which deployments run which scheduled tasks, and that
# every task it names can be scheduled. Solid Queue checks the list only when a
# server boots, and only the Production deployment gets the full list, so a
# typo there would otherwise first show as a failed production deploy.
class RecurringScheduleTest < ActiveSupport::TestCase
  include RecurringScheduleTestHelper

  HOUSEKEEPING = %w[clear_solid_queue_finished_jobs sync_vehicle_authorizations].freeze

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

  test "sync_vehicle_authorizations runs hourly on every deployment including development" do
    dev_task = recurring_schedule.fetch("development").fetch("sync_vehicle_authorizations")
    assert_equal "SyncVehicleAuthorizationsJob", dev_task["class"]
    assert_predicate SolidQueue::RecurringTask.from_configuration("sync_vehicle_authorizations",
                                                                  **dev_task.symbolize_keys), :valid?

    [
      { environment: "Production" },
      { environment: "Staging" },
      { environment: nil },
      { environment: "Production", ghd: "2026-08-25 12:00" }
    ].each do |deployment|
      entry = tasks(**deployment).fetch("sync_vehicle_authorizations")
      assert_equal "SyncVehicleAuthorizationsJob", entry["class"], deployment.inspect
      assert_equal dev_task["schedule"], entry["schedule"], deployment.inspect
    end
  end

  # 2027's August opens on a Sunday, 2028's on a Tuesday: the second Monday
  # falls on the 9th in one and the 14th, its latest date, in the other.
  test "the training reminder goes out on July's Mondays and August's first two" do
    schedules = tasks(environment: "Production").filter_map do |_, options|
      Fugit.parse("#{options["schedule"]} #{Time.zone.tzinfo.name}") if options["class"] == "InPersonTrainingReminderJob"
    end

    { 2027 => %w[7/5 7/12 7/19 7/26 8/2 8/9], 2028 => %w[7/3 7/10 7/17 7/24 7/31 8/7 8/14] }.each do |year, mondays|
      times = schedules.flat_map { it.within(Time.zone.local(year)..Time.zone.local(year + 1)) }.sort
      assert_equal mondays.map { "#{it} 08:00" }, times.map { it.strftime("%-m/%-d %H:%M") }
    end
  end

  private

  def tasks(**deployment)
    recurring_schedule(**deployment).fetch("production")
  end
end
