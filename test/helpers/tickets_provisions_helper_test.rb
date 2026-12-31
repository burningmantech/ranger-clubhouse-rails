# frozen_string_literal: true

require "test_helper"

class TicketsProvisionsHelperTest < ActionView::TestCase
  include DateTimeHelper

  test "dollars prints cents only when there are some" do
    assert_equal "$12.50", dollars(12.5) # a float mail price; "%g" printed "$12.5"
    assert_equal "$40", dollars(40)
    assert_equal "$40", dollars(40.0)
    assert_equal "$1,250", dollars(1250)
  end

  test "dollars prints nothing for an unset price" do
    assert_nil dollars(nil)
  end

  test "entry_time formats any time, a date at 00:01, or nil" do
    any = AccessDocument.new(access_any_time: true)
    dated = AccessDocument.new(access_date: Time.zone.local(2026, 8, 27, 0, 0, 0))
    missing = AccessDocument.new

    assert_equal "any time", entry_time(any)
    assert_equal "Thu Aug 27 @ 00:01", entry_time(dated)
    assert_nil entry_time(missing)
    assert_nil entry_time(nil)
  end

  test "entry_rule formats any time, on or after date, or nil" do
    any = AccessDocument.new(access_any_time: true)
    dated = AccessDocument.new(access_date: Time.zone.local(2026, 8, 27, 0, 0, 0))
    missing = AccessDocument.new

    assert_equal "any time", entry_rule(any)
    assert_equal "on or after Thu Aug 27 @ 00:01", entry_rule(dated)
    assert_nil entry_rule(missing)
    assert_nil entry_rule(nil)
  end

  FakePresenter = Data.define(:ticket, :using_vehicle_pass?, :using_gift_ticket?)

  test "unclaimed_ticket_note covers every missing combination and nil when both are claimed" do
    both = FakePresenter.new(ticket: Object.new, using_vehicle_pass?: true, using_gift_ticket?: false)
    assert_nil unclaimed_ticket_note(both)

    neither = FakePresenter.new(ticket: nil, using_vehicle_pass?: false, using_gift_ticket?: false)
    assert_equal "No ticket or Vehicle Pass claimed.", unclaimed_ticket_note(neither)

    ticket_only = FakePresenter.new(ticket: Object.new, using_vehicle_pass?: false, using_gift_ticket?: false)
    assert_equal "No Vehicle Pass claimed.", unclaimed_ticket_note(ticket_only)

    pass_only = FakePresenter.new(ticket: nil, using_vehicle_pass?: true, using_gift_ticket?: false)
    assert_equal "No ticket claimed.", unclaimed_ticket_note(pass_only)

    gift_only = FakePresenter.new(ticket: nil, using_vehicle_pass?: false, using_gift_ticket?: true)
    assert_equal "No Staff Credential, Special Price Ticket or Vehicle Pass claimed.",
                 unclaimed_ticket_note(gift_only)

    gift_and_pass = FakePresenter.new(ticket: nil, using_vehicle_pass?: true, using_gift_ticket?: true)
    assert_equal "No Staff Credential or Special Price Ticket claimed.",
                 unclaimed_ticket_note(gift_and_pass)
  end
end
