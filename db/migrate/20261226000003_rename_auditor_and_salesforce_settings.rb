# frozen_string_literal: true

# Moves the stored values of seven settings to their new names. The auditor one
# also turns around: it said registration was closed, and now says it is open.
class RenameAuditorAndSalesforceSettings < ActiveRecord::Migration[8.1]
  SALESFORCE_NAMES = {
    "SFEnableWritebacks" => "SalesforceEnableWritebacks",
    "SFprdAuthUrl" => "SalesforceAuthUrl",
    "SFprdClientId" => "SalesforceClientId",
    "SFprdClientSecret" => "SalesforceClientSecret",
    "SFprdPassword" => "SalesforcePassword",
    "SFprdUsername" => "SalesforceUsername"
  }.freeze
  AUDITOR_DISABLED = "AuditorRegistrationDisabled"
  AUDITOR_ENABLED = "AuditorRegistrationEnabled"

  class MigrationSetting < ActiveRecord::Base
    self.table_name = "setting"
  end

  def up
    rename(SALESFORCE_NAMES)
    rename_inverted(AUDITOR_DISABLED, AUDITOR_ENABLED)
  end

  def down
    rename(SALESFORCE_NAMES.invert)
    rename_inverted(AUDITOR_ENABLED, AUDITOR_DISABLED)
  end

  private

  def rename(names)
    names.each { |from, to| MigrationSetting.where(name: from).update_all(name: to) }
  end

  # A NULL value reads as the setting's default, which turned around as well, so
  # it stays NULL. Any other value is read as Setting.cast_value reads it.
  def rename_inverted(from, to)
    setting = MigrationSetting.find_by(name: from)
    return unless setting

    value = (!ActiveModel::Type::Boolean.new.cast(setting.value)).to_s unless setting.value.nil?
    setting.update_columns(name: to, value:)
  end
end
