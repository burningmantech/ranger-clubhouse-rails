# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261227000001_rename_work_access_pass_to_sap.rb")

class RenameWorkAccessPassToSapTest < ActiveSupport::TestCase
  include TrainingSlotTestHelper

  MIGRATION = RenameWorkAccessPassToSap

  test "settings move to their SAP names up and back down" do
    store(MIGRATION::SETTING_NAMES.keys.index_with { |name| "2026-08-10" })

    run_step(:rename_settings, MIGRATION::SETTING_NAMES)

    MIGRATION::SETTING_NAMES.each do |old, new|
      assert_equal "2026-08-10", Setting.find_by(name: new)&.value
      assert_includes Setting::DESCRIPTIONS, new
      assert_not Setting.exists?(name: old)
    end

    run_step(:rename_settings, MIGRATION::SETTING_NAMES.invert)

    MIGRATION::SETTING_NAMES.each_key do |old|
      assert_equal "2026-08-10", Setting.find_by(name: old)&.value
    end
    assert_empty Setting.where(name: MIGRATION::SETTING_NAMES.values)
  end

  test "settings keep the more recently saved value when both names exist" do
    earlier = Time.zone.local(2026, 8, 1, 10, 0, 0)
    later = Time.zone.local(2026, 8, 2, 10, 0, 0)

    Setting.insert_all([
      { name: "TAS_DefaultWAPDate", value: "2026-08-12", updated_at: later },
      { name: "TAS_DefaultSAPDate", value: "2026-08-10", updated_at: earlier },
      { name: "TAS_DefaultAlphaWAPDate", value: "2026-08-18", updated_at: earlier },
      { name: "TAS_DefaultAlphaSAPDate", value: "2026-08-20", updated_at: later }
    ])

    run_step(:rename_settings, MIGRATION::SETTING_NAMES)

    assert_equal [["TAS_DefaultSAPDate", "2026-08-12"]],
                 Setting.where(name: %w[TAS_DefaultWAPDate TAS_DefaultSAPDate]).pluck(:name, :value)
    assert_equal [["TAS_DefaultAlphaSAPDate", "2026-08-20"]],
                 Setting.where(name: %w[TAS_DefaultAlphaWAPDate TAS_DefaultAlphaSAPDate]).pluck(:name, :value)

    # A second run when only the target names exist changes nothing.
    run_step(:rename_settings, MIGRATION::SETTING_NAMES)
    assert_equal "2026-08-12", Setting.find_by(name: "TAS_DefaultSAPDate")&.value
    assert_equal "2026-08-20", Setting.find_by(name: "TAS_DefaultAlphaSAPDate")&.value
  end

  test "settings keep the more recently saved value when both names exist on down" do
    earlier = Time.zone.local(2026, 8, 1, 10, 0, 0)
    later = Time.zone.local(2026, 8, 2, 10, 0, 0)

    Setting.insert_all([
      { name: "TAS_DefaultSOSAPDate", value: "2026-08-16", updated_at: later },
      { name: "TAS_DefaultSOWAPDate", value: "2026-08-14", updated_at: earlier }
    ])

    run_step(:rename_settings, MIGRATION::SETTING_NAMES.invert)

    assert_equal [["TAS_DefaultSOWAPDate", "2026-08-16"]],
                 Setting.where(name: %w[TAS_DefaultSOSAPDate TAS_DefaultSOWAPDate]).pluck(:name, :value)
  end

  test "slot text from 2026 on changes from Work Access Pass and WAP to Setup Access Pass and SAP, while 2025 stays" do
    old_text = "Sign up for this shift to get a Work Access Pass (WAP) for early entry."
    new_text = "Sign up for this shift to get a Setup Access Pass (SAP) for early entry."
    other_text = "Bring water and a headlamp."

    slot_2026 = create_slot(positions(:ood_position), begins: Time.zone.local(2026, 8, 20, 9), url: old_text)
    slot_2027 = create_slot(positions(:ood_position), begins: Time.zone.local(2027, 8, 20, 9), url: old_text)
    untouched_2026 = create_slot(positions(:ood_position), begins: Time.zone.local(2026, 8, 20, 9), url: other_text)
    slot_2025 = create_slot(positions(:ood_position), begins: Time.zone.local(2025, 8, 20, 9), url: old_text)

    run_step(:rewrite_slot_text)

    assert_equal new_text, slot_2026.reload.url
    assert_equal new_text, slot_2027.reload.url
    assert_equal other_text, untouched_2026.reload.url
    assert_equal old_text, slot_2025.reload.url

    # Re-running after conversion changes nothing.
    run_step(:rewrite_slot_text)
    assert_equal new_text, slot_2026.reload.url
    assert_equal new_text, slot_2027.reload.url
  end

  test "alert description changes from Work Access Pass to Setup Access Pass and leaves other alerts alone" do
    old_description = "Event tickets and Work Access Passes are available to be claimed."
    new_description = "Event tickets and Setup Access Passes are available to be claimed."
    other_description = "Shift changes and reminders."

    ticketing_alert = Alert.create!(title: "Ticketing Test", description: old_description)
    other_alert = Alert.create!(title: "Other Test", description: other_description)

    run_step(:rewrite_alert_text)

    assert_equal new_description, ticketing_alert.reload.description
    assert_equal other_description, other_alert.reload.description

    # Re-running after conversion changes nothing.
    run_step(:rewrite_alert_text)
    assert_equal new_description, ticketing_alert.reload.description
    assert_equal other_description, other_alert.reload.description
  end

  test "access_document.type enum holds exactly the values the model names" do
    column = AccessDocument.columns_hash["type"]
    enum_values = column.sql_type.scan(/'([^']+)'/).flatten

    assert_not column.null
    assert_equal AccessDocument::TYPE_LABELS.keys.sort, enum_values.sort
  end

  private

  def store(values)
    Setting.insert_all(values.map { |name, value| { name:, value: } })
  end

  def run_step(method, *args)
    ActiveRecord::Migration.suppress_messages { MIGRATION.new.send(method, *args) }
  end
end
