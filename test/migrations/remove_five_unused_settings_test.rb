# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20270101000002_remove_five_unused_settings.rb")

class RemoveFiveUnusedSettingsTest < ActiveSupport::TestCase
  test "up deletes the five settings and no other" do
    Setting.insert_all(RemoveFiveUnusedSettings::NAMES.map { |name| { name:, value: "leftover" } })
    kept = Setting.where.not(name: RemoveFiveUnusedSettings::NAMES).pluck(:name).sort

    ActiveRecord::Migration.suppress_messages { RemoveFiveUnusedSettings.new.up }

    assert_equal kept, Setting.pluck(:name).sort
    assert_empty RemoveFiveUnusedSettings::NAMES & Setting::DESCRIPTIONS.keys
  end
end
