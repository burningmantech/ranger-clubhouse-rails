# frozen_string_literal: true

# Indexes for reads that scanned whole tables (audit batch J). Each names the
# finding it answers; test/lib/speed_indexes_test.rb fails when one is missing.
# Each step checks first, so a run that stopped part way (index DDL does not roll
# back) can be run again.
class AddReadPathIndexes < ActiveRecord::Migration[8.1]
  def change
    # OPT-PERF-DATA-02: Shift Drops and the Action Log filter by event and dates.
    # The new index starts with event, so action_logs_event is its prefix.
    add_index :action_logs, [:event, :created_at], if_not_exists: true
    remove_index :action_logs, :event, name: "action_logs_event", if_exists: true

    # OPT-PERF-DATA-03: Mail Log and RBS Messages count and page by date.
    add_index :mail_log, [:created_at, :id], if_not_exists: true
    add_index :broadcast_message, :created_at, if_not_exists: true

    # OPT-PERF-DATA-04: who is on duty now (Mass Sign-Out reads every year).
    add_index :timesheet, [:off_duty, :on_duty], if_not_exists: true

    # OPT-PERF-DATA-08 and TR-MODELS-04: Correction Stats' year window and the
    # logs of one timesheet entry.
    add_index :timesheet_log, :created_at, if_not_exists: true
    add_index :timesheet_log, :timesheet_id, if_not_exists: true

    # TR-MODELS-04: the applicant list preloads the person by BPGUID.
    add_index :person, :bpguid, if_not_exists: true

    # OPT-PERF-DATA-09: the geocoding, daily report and photo queue jobs.
    add_index :person, :geocoding_status, if_not_exists: true
    add_index :person_status, :created_at, if_not_exists: true
    add_index :person_photo, [:status, :created_at], if_not_exists: true

    # OPT-PERF-DATA-10: the Radio Checkout report's year window, with no person.
    add_index :person_asset, :checked_out, if_not_exists: true
  end
end
