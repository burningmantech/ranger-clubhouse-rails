# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261226000003_rename_auditor_and_salesforce_settings.rb")

class RenameAuditorAndSalesforceSettingsTest < ActiveSupport::TestCase
  MIGRATION = RenameAuditorAndSalesforceSettings

  test "up moves every Salesforce value to a name the Clubhouse defines, and down moves it back" do
    store(MIGRATION::SALESFORCE_NAMES.keys.index_with { |name| "value of #{name}" })

    migrate(:up)

    MIGRATION::SALESFORCE_NAMES.each do |old, new|
      assert_equal "value of #{old}", Setting.find_by(name: new)&.value
      assert_includes Setting::DESCRIPTIONS, new
    end
    assert_empty Setting.where(name: MIGRATION::SALESFORCE_NAMES.keys)

    migrate(:down)

    MIGRATION::SALESFORCE_NAMES.each_key { |old| assert_equal "value of #{old}", Setting.find_by(name: old)&.value }
  end

  # What the old setting's value meant for the page: "" and NULL were both open.
  { "true" => false, "1" => false, "false" => true, "0" => true, "" => true, nil => true }.each do |disabled, open|
    test "registration disabled #{disabled.inspect} becomes enabled #{open}" do
      store(MIGRATION::AUDITOR_DISABLED => disabled)

      migrate(:up)

      assert_not Setting.exists?(name: MIGRATION::AUDITOR_DISABLED)
      assert Setting.exists?(name: Setting::AUDITOR_REGISTRATION_ENABLED)
      assert_equal open, Setting.get_value(Setting::AUDITOR_REGISTRATION_ENABLED)
    end
  end

  test "down closes registration again where it was closed" do
    store(MIGRATION::AUDITOR_ENABLED => "false")

    migrate(:down)

    assert_equal "true", Setting.where(name: MIGRATION::AUDITOR_DISABLED).pick(:value)
  end

  test "a setting nobody saved stays unsaved, and registration stays open" do
    assert_no_difference(-> { Setting.count }) { migrate(:up) }

    assert Setting.get_value(Setting::AUDITOR_REGISTRATION_ENABLED)
  end

  private

  def store(values)
    Setting.insert_all(values.map { |name, value| { name:, value: } })
  end

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { MIGRATION.new.public_send(direction) }
  end
end
