# frozen_string_literal: true

# A public key for an application that cannot be guessed or counted through,
# for the applicant's link (/volunteer/:id). Version 7, so 74 of its bits are
# random.
#
# Nullable on purpose: during a rolling deploy the old containers still insert
# applications without one, and a row with none must still work on VC pages.
class AddUuidToProspectiveApplication < ActiveRecord::Migration[8.1]
  class MigrationApplication < ActiveRecord::Base
    self.table_name = "prospective_application"
  end

  def up
    # DDL is committed at once here, so a run that died in the backfill left
    # the column and index behind: the next run picks up where it stopped.
    add_column :prospective_application, :uuid, :string, limit: 36, if_not_exists: true
    add_index :prospective_application, :uuid, unique: true, if_not_exists: true

    backfill_uuids
  end

  def down
    remove_column :prospective_application, :uuid
  end

  private

  def backfill_uuids
    MigrationApplication.where(uuid: nil).in_batches(of: 1000) do |batch|
      batch.pluck(:id).each do |id|
        MigrationApplication.where(id:).update_all(uuid: SecureRandom.uuid_v7)
      end
    end
  end
end
