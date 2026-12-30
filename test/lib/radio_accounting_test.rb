# frozen_string_literal: true

require "test_helper"

# Unit tests for RadioAccounting.
#
# Inputs are plain structs shaped like PersonAsset rows (row.asset.type /
# row.asset.shift_only / row.asset.asset_group_id) — no fixtures involved.
class RadioAccountingTest < ActiveSupport::TestCase
  FakeAsset = Struct.new(:type, :shift_only, :asset_group_id)
  FakeRow = Struct.new(:asset)

  def radio_row(shift_only: true)
    FakeRow.new(FakeAsset.new(Asset::TYPE_RADIO, shift_only))
  end

  def gear_row(shift_only: true)
    FakeRow.new(FakeAsset.new(Asset::TYPE_GEAR, shift_only))
  end

  # Build a Result the way the HQ shift page does: shift radios are the
  # shift-only radios, event radios are the rest.
  def accounting_for(shift: 0, event: 0, max: 0)
    rows = Array.new(shift) { radio_row } + Array.new(event) { radio_row(shift_only: false) }
    RadioAccounting.accounting(rows, max)
  end

  # --- accounting ---

  test "a radio from a granted group stays outside the event radio limit" do
    granted = FakeRow.new(FakeAsset.new(Asset::TYPE_RADIO, false, 7))
    result = RadioAccounting.accounting([granted, radio_row(shift_only: false)], 1, granted_group_ids: [7])

    assert_equal 0, result.shift_radios
    assert_equal 1, result.event_radios
    assert_equal 1, result.granted_radios
    assert_equal 0, result.collect_at_shift_end

    # Without the grant it is an event radio over the limit.
    without_grant = RadioAccounting.accounting([granted, radio_row(shift_only: false)], 1)
    assert_equal 2, without_grant.event_radios
    assert_equal 0, without_grant.granted_radios
    assert_equal 1, without_grant.collect_at_shift_end
  end

  test "no checked-out assets yields all-zero accounting" do
    result = RadioAccounting.accounting([], 2)

    assert_equal 0, result.shift_radios
    assert_equal 0, result.event_radios
    assert_equal 0, result.granted_radios
    assert_equal 0, result.collect_at_shift_end
  end

  test "non-radio assets are ignored" do
    result = RadioAccounting.accounting([gear_row, gear_row(shift_only: false)], 1)

    assert_equal 0, result.shift_radios
    assert_equal 0, result.event_radios
    assert_equal 0, result.granted_radios
    assert_equal 0, result.collect_at_shift_end
  end

  test "shift radios are all collected now" do
    result = accounting_for(shift: 2, max: 1)

    assert_equal 2, result.shift_radios
    assert_equal 0, result.event_radios
    assert_equal 0, result.granted_radios
    assert_equal 0, result.collect_at_shift_end
  end

  test "event radios within the limit are only due back when done rangering" do
    result = accounting_for(event: 2, max: 3)

    assert_equal 0, result.shift_radios
    assert_equal 2, result.event_radios
    assert_equal 0, result.granted_radios
    assert_equal 0, result.collect_at_shift_end
  end

  test "event radios above the limit are collected at shift end" do
    result = accounting_for(event: 3, max: 1)

    assert_equal 0, result.shift_radios
    assert_equal 3, result.event_radios
    assert_equal 0, result.granted_radios
    assert_equal 2, result.collect_at_shift_end
  end

  test "shift radios and over-limit event radios add up for collection now" do
    result = accounting_for(shift: 1, event: 3, max: 2)

    assert_equal 1, result.shift_radios
    assert_equal 3, result.event_radios
    assert_equal 0, result.granted_radios
    assert_equal 1, result.collect_at_shift_end
  end

  test "event radios with a zero limit are all collected at shift end" do
    result = accounting_for(event: 2, max: 0)

    assert_equal 0, result.shift_radios
    assert_equal 2, result.event_radios
    assert_equal 0, result.granted_radios
    assert_equal 2, result.collect_at_shift_end
  end
end
