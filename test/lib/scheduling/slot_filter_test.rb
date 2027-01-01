# frozen_string_literal: true

require "test_helper"

# OPT-DUP-13: the filter bar Bulk Edit and Copy Slots share.
class Scheduling::SlotFilterTest < ActiveSupport::TestCase
  setup do
    @morning = Slot.new(description: "Burn", begins: Time.zone.local(2026, 8, 29, 9, 0), active: true)
    @evening = Slot.new(description: "burn night", begins: Time.zone.local(2026, 8, 29, 18, 30), active: false)
    @blank = Slot.new(description: "", begins: Time.zone.local(2026, 8, 30, 9, 0), active: true)
    @slots = [@morning, @evening, @blank]
  end

  test "options are the distinct choices of the whole set" do
    descriptions, dates, times, datetimes = Scheduling::SlotFilter.options(@slots)

    assert_equal ["Burn", "burn night"], descriptions
    assert_equal [Date.new(2026, 8, 29), Date.new(2026, 8, 30)], dates
    assert_equal 2, times.size
    assert_equal @slots.map(&:begins).sort, datetimes
  end

  test "apply keeps only the slots every given filter matches" do
    assert_equal [@morning, @blank], Scheduling::SlotFilter.apply(@slots, { active: "active" })
    assert_equal [@morning], Scheduling::SlotFilter.apply(@slots, { active: "active", date: "2026-08-29" })
    assert_equal [@evening], Scheduling::SlotFilter.apply(@slots, { datetime: @evening.begins.iso8601 })
    assert_equal @slots, Scheduling::SlotFilter.apply(@slots, {})
  end
end
