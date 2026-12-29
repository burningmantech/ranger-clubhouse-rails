# frozen_string_literal: true

# Links the two halves of a split shift: ending an on-duty shift and starting a
# new shift in another position at the same instant. Each unique index allows
# any number of NULL rows in MariaDB, and ON DELETE SET NULL clears the link
# when the other entry is deleted (including bulk deletes like
# GroundHogDay.reopen_timesheets, which bypass model callbacks).
class AddSplitShiftLinksToTimesheet < ActiveRecord::Migration[8.1]
  def change
    change_table :timesheet, bulk: true do |t|
      t.bigint :previous_timesheet_id, unsigned: true
      t.bigint :next_timesheet_id, unsigned: true
      t.index :previous_timesheet_id, unique: true
      t.index :next_timesheet_id, unique: true
    end

    add_foreign_key :timesheet, :timesheet, column: :previous_timesheet_id, on_delete: :nullify
    add_foreign_key :timesheet, :timesheet, column: :next_timesheet_id, on_delete: :nullify
  end
end
