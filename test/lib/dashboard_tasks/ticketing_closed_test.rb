# frozen_string_literal: true

require "test_helper"
require "ostruct"

class DashboardTasks::TicketingClosedTest < ActiveSupport::TestCase
  def facts(**overrides) = DashboardFacts.new(**overrides)

  def access_doc(type: AccessDocument::GIFT, status: AccessDocument::QUALIFIED,
                 delivery_method: AccessDocument::DELIVERY_NONE)
    AccessDocument.new(type:, status:, delivery_method:)
  end

  def package(access_documents: [], gift_items: [], lsd_items: [], provisions: nil,
              provisions_bankable: true, provisions_banked: false, provision_records: [],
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

  test "ticketing period not closed is skipped" do
    result = DashboardTasks::TicketingClosed.check(
      facts(ticketing_period: "open", ticketing_package: package)
    )
    assert_equal DashboardTask::STATUS_SKIP, result.result
  end

  test "nil ticketing package is skipped even when period closed" do
    result = DashboardTasks::TicketingClosed.check(
      facts(ticketing_period: "closed", ticketing_package: nil)
    )
    assert_equal DashboardTask::STATUS_SKIP, result.result
  end

  test "closed period with package is completed with tickets and ticketing_open false" do
    pkg = package(
      access_documents: [
        access_doc(type: AccessDocument::SPT, status: AccessDocument::CLAIMED,
                   delivery_method: AccessDocument::DELIVERY_WILL_CALL),
        access_doc(type: AccessDocument::STAFF_CREDENTIAL, status: AccessDocument::BANKED),
        access_doc(type: AccessDocument::SPT, status: AccessDocument::QUALIFIED)
      ],
      gift_items: [access_doc(type: AccessDocument::GIFT, status: AccessDocument::CLAIMED,
                              delivery_method: AccessDocument::DELIVERY_POSTAL)],
      lsd_items: [access_doc(type: AccessDocument::LSD, status: AccessDocument::CLAIMED,
                             delivery_method: AccessDocument::DELIVERY_WILL_CALL)],
      provisions_banked: false,
      provision_records: [:p1, :p2],
      started_at: Time.utc(2026, 6, 1),
      finished_at: nil,
      lsd_finished_at: nil
    )

    result = DashboardTasks::TicketingClosed.check(
      facts(ticketing_period: "closed", ticketing_package: pkg)
    )

    assert_equal DashboardTask::STATUS_COMPLETED, result.result
    assert_equal "dashboard_tickets", result.partial
    assert_equal false, result.payload.ticketing_open

    tickets = result.payload.tickets
    # 1 claimed regular ticket + 1 gift + 1 lsd = 3 claimed
    assert_equal 3, tickets.claimed.length
    assert_equal 1, tickets.banked_count
    assert_equal 1, tickets.qualified_count
    assert_equal [:p1, :p2], tickets.provision_items
    assert tickets.not_finished
    assert tickets.lsd_waiting
  end

  test "title metadata" do
    assert_equal "Ticketing Has Closed", DashboardTasks::TicketingClosed.title
  end

  test "period metadata" do
    assert_equal [DashboardTask::BEFORE_EVENT], DashboardTasks::TicketingClosed.period
  end
end
