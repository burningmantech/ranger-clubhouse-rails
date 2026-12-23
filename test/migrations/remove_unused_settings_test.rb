# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261222000001_remove_unused_settings.rb")

class RemoveUnusedSettingsTest < ActiveSupport::TestCase
  test "up deletes the six settings and no other" do
    Setting.insert_all(RemoveUnusedSettings::NAMES.map { |name| { name:, value: "leftover" } })
    kept = Setting.where.not(name: RemoveUnusedSettings::NAMES).pluck(:name).sort

    ActiveRecord::Migration.suppress_messages { RemoveUnusedSettings.new.up }

    assert_equal kept, Setting.pluck(:name).sort
    assert_empty RemoveUnusedSettings::NAMES & Setting::DESCRIPTIONS.keys
  end
end
