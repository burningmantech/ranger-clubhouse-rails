# frozen_string_literal: true

require "test_helper"
require "ostruct"

class DashboardTasks::TicketingOpenTest < ActiveSupport::TestCase
  def facts(**overrides) = DashboardFacts.new(**overrides)

  def access_doc(type: AccessDocument::SPT, status: AccessDocument::QUALIFIED,
                 delivery_method: AccessDocument::DELIVERY_NONE, name: nil)
    AccessDocument.new(type:, status:, delivery_method:, name:)
  end

  def package(access_documents: [], gift_items: [], lsd_items: [], provisions: nil,
              provisions_bankable: true, provisions_banked: true, provision_records: [],
              shift_radios: 0, radio_groups: [], started_at: nil, finished_at: nil,
              lsd_finished_at: nil)
    OpenStruct.new(
      access_documents:,
      gift_items:,
      lsd_items:,
      provisions:,
      provisions_bankable:,
      provisions_banked:,
      provision_records:,
      shift_radios:,
      radio_groups:,
      started_at:,
      finished_at:,
      lsd_finished_at:
    )
  end

  test "skips when ticketing_period is not open" do
    result = DashboardTasks::TicketingOpen.check(facts(ticketing_period: "closed", ticketing_package: package))
    assert_equal DashboardTask::STATUS_SKIP, result.result
  end

  test "skips when ticketing_period is nil" do
    result = DashboardTasks::TicketingOpen.check(facts(ticketing_period: nil, ticketing_package: package))
    assert_equal DashboardTask::STATUS_SKIP, result.result
  end

  test "skips when ticketing_package is nil even if period is open" do
    result = DashboardTasks::TicketingOpen.check(facts(ticketing_period: "open", ticketing_package: nil))
    assert_equal DashboardTask::STATUS_SKIP, result.result
  end

  test "action needed when qualified_count > 0" do
    pkg = package(access_documents: [access_doc(type: AccessDocument::SPT, status: AccessDocument::QUALIFIED)])
    result = DashboardTasks::TicketingOpen.check(facts(ticketing_period: "open", ticketing_package: pkg))

    assert_equal DashboardTask::STATUS_ACTION_NEEDED, result.result
    assert_equal "dashboard_tickets", result.partial
    assert result.immediate
    assert result.payload.ticketing_open
    assert_equal 1, result.payload.tickets.qualified_count
  end

  test "action needed when started Ranger order is not finished (missing timestamp)" do
    pkg = package(started_at: Time.utc(2026, 6, 1), finished_at: nil)
    result = DashboardTasks::TicketingOpen.check(facts(ticketing_period: "open", ticketing_package: pkg))

    assert_equal DashboardTask::STATUS_ACTION_NEEDED, result.result
    assert_equal "dashboard_tickets", result.partial
    assert result.immediate
    assert result.payload.tickets.not_finished
  end

  test "action needed when finished_at is stamped but a claimed SPT still needs delivery" do
    pkg = package(
      access_documents: [access_doc(type: AccessDocument::SPT, status: AccessDocument::CLAIMED,
                                    delivery_method: AccessDocument::DELIVERY_NONE)],
      started_at: Time.utc(2026, 6, 1),
      finished_at: Time.utc(2026, 6, 2)
    )
    result = DashboardTasks::TicketingOpen.check(facts(ticketing_period: "open", ticketing_package: pkg))

    assert_equal DashboardTask::STATUS_ACTION_NEEDED, result.result
    assert result.payload.tickets.not_finished
  end

  test "action needed when LSD items are waiting (unclaimed, missing delivery, or unconfirmed)" do
    # Unclaimed LSD item even when Ranger order is finished.
    pkg = package(
      access_documents: [access_doc(type: AccessDocument::STAFF_CREDENTIAL, status: AccessDocument::CLAIMED,
                                    delivery_method: AccessDocument::DELIVERY_WILL_CALL)],
      lsd_items: [access_doc(type: AccessDocument::LSD, status: AccessDocument::QUALIFIED)],
      started_at: Time.utc(2026, 6, 1),
      finished_at: Time.utc(2026, 6, 2)
    )
    result = DashboardTasks::TicketingOpen.check(facts(ticketing_period: "open", ticketing_package: pkg))
    assert_equal DashboardTask::STATUS_ACTION_NEEDED, result.result
    assert result.payload.tickets.lsd_waiting
    assert_not result.payload.tickets.not_finished

    # Stamped lsd_finished_at but claimed LSD item has no delivery method -> still waiting.
    pkg_no_delivery = package(
      lsd_items: [access_doc(type: AccessDocument::LSD, status: AccessDocument::CLAIMED,
                             delivery_method: AccessDocument::DELIVERY_NONE)],
      lsd_finished_at: Time.utc(2026, 6, 2)
    )
    result2 = DashboardTasks::TicketingOpen.check(facts(ticketing_period: "open", ticketing_package: pkg_no_delivery))
    assert_equal DashboardTask::STATUS_ACTION_NEEDED, result2.result
    assert result2.payload.tickets.lsd_waiting
  end

  test "completed when Ranger order and LSD order are both finished" do
    pkg = package(
      access_documents: [access_doc(type: AccessDocument::SPT, status: AccessDocument::CLAIMED,
                                    delivery_method: AccessDocument::DELIVERY_WILL_CALL)],
      lsd_items: [access_doc(type: AccessDocument::LSD, status: AccessDocument::CLAIMED,
                             delivery_method: AccessDocument::DELIVERY_POSTAL)],
      started_at: Time.utc(2026, 6, 1),
      finished_at: Time.utc(2026, 6, 2),
      lsd_finished_at: Time.utc(2026, 6, 3)
    )
    result = DashboardTasks::TicketingOpen.check(facts(ticketing_period: "open", ticketing_package: pkg))

    assert_equal DashboardTask::STATUS_COMPLETED, result.result
    assert_equal "dashboard_tickets", result.partial
    assert result.payload.ticketing_open
    assert_equal 0, result.payload.tickets.qualified_count
    assert_not result.payload.tickets.not_finished
    assert_not result.payload.tickets.lsd_waiting
  end

  test "completed when ticketing never started and no tickets or LSD items wait" do
    pkg = package(access_documents: [], started_at: nil, finished_at: nil)
    result = DashboardTasks::TicketingOpen.check(facts(ticketing_period: "open", ticketing_package: pkg))

    assert_equal DashboardTask::STATUS_COMPLETED, result.result
    assert result.payload.ticketing_open
  end

  test "skip_period excludes post-event and after-event" do
    assert_equal [DashboardTask::POST_EVENT, DashboardTask::AFTER_EVENT],
                 DashboardTasks::TicketingOpen.skip_period
  end

  test "title is set" do
    assert_equal "Claim Tickets, Vehicle Passes, and Setup Access Passes",
                 DashboardTasks::TicketingOpen.title
  end
end
