# frozen_string_literal: true

require "test_helper"

class AssetManagement::Records::CreateFormTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers

  setup do
    travel_to Time.zone.local(2026, 4, 16, 12, 0, 0)
    Current.reset
    Current.person = person(:auditor_ranger)

    ActionLog.delete_all
    PersonAsset.delete_all
    Asset.delete_all
  end

  teardown do
    Current.reset
    travel_back
  end

  test "blank copies creates a single asset using defaults" do
    form = AssetManagement::Records::CreateForm.new(barcode: "RAD-100")

    assert_difference("Asset.count", 1) do
      assert form.save
    end

    asset = Asset.last
    assert_equal "RAD-100", asset.barcode
    assert_equal Asset::TYPE_RADIO, asset.type
    assert_equal Current.year, asset.year
    assert asset.shift_only?
    assert_nil asset.asset_group_id
  end

  test "multiple copies preserve zero padding" do
    form = AssetManagement::Records::CreateForm.new(barcode: "ITEM007", copies: "3")

    assert_difference("Asset.count", 3) do
      assert form.save
    end

    assert_equal %w[ITEM007 ITEM008 ITEM009], Asset.order(:barcode).pluck(:barcode)
  end

  test "multiple copies require a numeric barcode segment" do
    form = AssetManagement::Records::CreateForm.new(barcode: "RADIO", copies: "2")

    assert_no_difference("Asset.count") do
      assert_not form.save
    end

    assert_includes form.errors[:barcode], "The barcode must include a number when creating multiple copies."
  end

  test "batch creation rolls back if any asset is invalid" do
    create_asset(barcode: "DUP100")
    form = AssetManagement::Records::CreateForm.new(barcode: "DUP100", copies: "3")

    assert_no_difference("Asset.count") do
      assert_not form.save
    end

    assert_includes form.errors[:barcode], "Barcode has already been taken."
    assert_equal ["DUP100"], Asset.order(:barcode).pluck(:barcode)
  end

  test "more copies than one submit may create are refused before any is built" do
    form = AssetManagement::Records::CreateForm.new(barcode: "RAD-100", copies: "1001")

    assert_no_difference "Asset.count" do
      assert_not form.save
    end
    assert_equal ["Copies must be 1,000 or fewer."], form.errors[:copies]
  end

  test "an unreadable expiry is reported with the form's own errors" do
    form = AssetManagement::Records::CreateForm.new(barcode: "RAD-100", copies: "0", expires_at: "soon")

    assert_not form.save
    assert_includes form.errors[:copies], "Copies must be a positive whole number."
    assert_includes form.errors[:expires_at],
                    "The expiration is not a date and time we could read. Pick one from the calendar."
  end

  test "an unreadable expiry fails the form" do
    form = AssetManagement::Records::CreateForm.new(barcode: "RAD-100", expires_at: "soon")

    assert_no_difference("Asset.count") do
      assert_not form.save
    end

    assert_includes form.errors[:expires_at],
                    "The expiration is not a date and time we could read. Pick one from the calendar."
  end

  private

  def create_asset(**attributes)
    Asset.create!(
      {
        barcode: "ASSET-#{next_sequence}",
        type: Asset::TYPE_RADIO,
        year: Current.year
      }.merge(attributes)
    )
  end

  def next_sequence
    @next_sequence = (@next_sequence || 0) + 1
  end
end
