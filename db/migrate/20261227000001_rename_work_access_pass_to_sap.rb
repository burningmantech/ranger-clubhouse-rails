# frozen_string_literal: true

# Renames access_document.type values work_access_pass(_so) to sap(_so), moves
# the three default SAP date settings to their SAP names, rewrites slot text
# from 2026 on, and updates the Ticketing alert description. `down` reverses
# the enum and settings and leaves slot and alert text alone.
#
# Every step can be run again from wherever a run stopped, so after an
# interrupted deploy only the deploy marker needs deleting (README, Deployment),
# with no repair by hand.
#
# The release before this one cannot read the new values: it finds no SAPs and
# reads the three dates as unset. Rolling back to it needs this migration's
# `down` too (README, "rolling back"), and nobody should save those three
# settings while the deploy rolls.
class RenameWorkAccessPassToSap < ActiveRecord::Migration[8.1]
  OTHER_TYPES = %w[
    gift_ticket
    lsd_ticket
    special_price_ticket
    staff_credential
    vehicle_pass_sp
    vehicle_pass_gift
    vehicle_pass_lsd
  ].freeze

  TYPE_NAMES = {
    "work_access_pass" => "sap",
    "work_access_pass_so" => "sap_so"
  }.freeze

  OLD_TYPES = (OTHER_TYPES + TYPE_NAMES.keys).freeze
  NEW_TYPES = (OTHER_TYPES + TYPE_NAMES.values).freeze
  BOTH_TYPES = (OLD_TYPES + TYPE_NAMES.values).freeze

  SETTING_NAMES = {
    "TAS_DefaultWAPDate" => "TAS_DefaultSAPDate",
    "TAS_DefaultAlphaWAPDate" => "TAS_DefaultAlphaSAPDate",
    "TAS_DefaultSOWAPDate" => "TAS_DefaultSOSAPDate"
  }.freeze

  FIRST_SLOT_YEAR = 2026

  class MigrationAccessDocument < ActiveRecord::Base
    self.table_name = "access_document"
    self.inheritance_column = "none"
  end

  class MigrationSetting < ActiveRecord::Base
    self.table_name = "setting"
  end

  class MigrationSlot < ActiveRecord::Base
    self.table_name = "slot"
  end

  class MigrationAlert < ActiveRecord::Base
    self.table_name = "alert"
  end

  def up
    change_column :access_document, :type, enum_type(BOTH_TYPES), null: false
    rename_document_types(TYPE_NAMES)
    change_column :access_document, :type, enum_type(NEW_TYPES), null: false
    rename_settings(SETTING_NAMES)
    rewrite_slot_text
    rewrite_alert_text
  end

  def down
    change_column :access_document, :type, enum_type(BOTH_TYPES), null: false
    rename_document_types(TYPE_NAMES.invert)
    change_column :access_document, :type, enum_type(OLD_TYPES), null: false
    rename_settings(SETTING_NAMES.invert)
  end

  private

  def enum_type(values)
    "enum(#{values.map { |value| "'#{value}'" }.join(",")})"
  end

  def rename_document_types(names)
    names.each { |from, to| MigrationAccessDocument.where(type: from).update_all(type: to) }
  end

  # Both names can exist after a deploy that was rolled back or a save made
  # during the roll; the later save is the one to keep.
  def rename_settings(names)
    names.each do |from, to|
      *older, latest = MigrationSetting.where(name: [from, to]).order(:updated_at, :id).to_a
      older.each(&:delete)
      latest&.update_columns(name: to)
    end
  end

  def rewrite_slot_text
    MigrationSlot.where(begins_year: FIRST_SLOT_YEAR..)
                 .where(MigrationSlot.arel_table[:url].matches("%Work Access Pass%"))
                 .find_each do |slot|
      slot.update_columns(url: slot.url.gsub("Work Access Pass", "Setup Access Pass").gsub("WAP", "SAP"))
    end
  end

  def rewrite_alert_text
    MigrationAlert.where(MigrationAlert.arel_table[:description].matches("%Work Access Pass%"))
                  .find_each do |alert|
      alert.update_columns(description: alert.description.gsub("Work Access Pass", "Setup Access Pass"))
    end
  end
end
