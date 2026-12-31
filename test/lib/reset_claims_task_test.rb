# frozen_string_literal: true

require "test_helper"
require "rake"

# bin/rails "clubhouse:reset_claims[year]" (lib/tasks/clubhouse.rake).
class ResetClaimsTaskTest < ActiveSupport::TestCase
  test "documents claimed in the year go back to qualified, however the claim was logged" do
    submitted = logged_document(:ar_vp_sp, "submitted", 2025 => { "status" => %w[qualified claimed] })
    used = logged_document(:ar_vp_gift, "used", 2025 => [["delivery_method", "none", "postal"], %w[status qualified claimed]])
    created = logged_document(:ar_sapso, "claimed", 2025 => { "type" => "sap_so", "status" => "claimed" })

    output = run_task("2025")

    assert_equal %w[qualified] * 3, [submitted, used, created].map { |row| row.reload.status }
    assert_match "Claimed in 2025: 3 access documents", output
    assert_equal "claims from 2025 reset", ActionLog.where(event: "access-document-update").last.message
  end

  test "documents claimed in another year, never claimed, or no longer in use are left alone" do
    earlier = logged_document(:ar_vp_sp, "used", 2024 => { "status" => %w[qualified claimed] })
    again = logged_document(:ar_spt, "used", 2025 => { "status" => %w[qualified claimed] }, 2026 => { "status" => %w[banked claimed] })
    unclaimed = logged_document(:ar_sap, "used", 2025 => { "status" => %w[claimed used] })
    cancelled = logged_document(:ar_vp_gift, "cancelled", 2025 => { "status" => %w[qualified claimed] })

    travel_to(Time.zone.local(2026, 12, 1)) { run_task("2025") }

    assert_equal %w[used used used cancelled], [earlier, again, unclaimed, cancelled].map { |row| row.reload.status }
  end

  test "an LSD ticket goes back to claimed, where it starts" do
    lsd = logged_document(:ar_vp_sp, "used", 2025 => { "status" => "claimed" })
    lsd.update_columns(type: "lsd_ticket")

    run_task("2025")

    assert_equal "claimed", lsd.reload.status
  end

  test "provisions claimed in the year go back to available" do
    used = updated_provision(:ar_meals, status: "used", consumed_year: 2025)
    by_admin = updated_provision(:ar_radio, status: "claimed", consumed_year: nil, updated_at: Time.zone.local(2025, 7))
    earlier = updated_provision(:ar_shower, status: "used", consumed_year: 2024, updated_at: Time.zone.local(2025, 7))
    banked = updated_provision(:cg_allocated_meals, status: "banked", consumed_year: 2025)

    assert_match "2 provisions to available", run_task("2025")
    assert_equal %w[available available used banked], [used, by_admin, earlier, banked].map { |row| row.reload.status }
  end

  test "the year defaults to this one" do
    this_year = logged_document(:ar_vp_sp, "used", 2026 => { "status" => %w[qualified claimed] })
    last_year = updated_provision(:ar_meals, status: "used", consumed_year: 2025)

    travel_to(Time.zone.local(2026, 12, 1)) { run_task }

    assert_equal %w[qualified used], [this_year.reload.status, last_year.reload.status]
  end

  test "it refuses to run outside development" do
    used = updated_provision(:ar_meals, status: "used", consumed_year: 2025)
    env = Rails.env
    Rails.env = "production"

    assert_raises(SystemExit) { run_task("2025") }
    assert_equal "used", used.reload.status
  ensure
    Rails.env = env
  end

  private

  # The fixture with a status and, by year, the changes its log holds.
  def logged_document(name, status, logs)
    access_document(name).tap do |row|
      row.update_columns(status:)
      logs.each do |year, changes|
        AccessDocumentChange.create!(record_id: row.id, operation: "modify", changes:, changer_person_id: 0,
                                     created_at: Time.zone.local(year, 6))
      end
    end
  end

  def updated_provision(name, attributes) = provision(name).tap { |row| row.update_columns(attributes) }

  # In a Rake application of its own, so no other test's tasks are loaded twice.
  def run_task(*args)
    capture_io do
      Rake.with_application do |rake|
        rake.define_task(Rake::Task, :environment)
        load Rails.root.join("lib/tasks/clubhouse.rake")
        rake["clubhouse:reset_claims"].invoke(*args)
      end
    end.first
  end
end
