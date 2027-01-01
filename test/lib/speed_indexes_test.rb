# frozen_string_literal: true

require "test_helper"

# The read-path indexes of db/migrate/20261231000003_add_read_path_indexes.rb.
# db/schema.rb on main is re-dumped from the owner's development database, and
# a dump taken before that database is migrated would silently drop these.
class SpeedIndexesTest < ActiveSupport::TestCase
  INDEXES = [
    ["OPT-PERF-DATA-02", :action_logs, [:event, :created_at]],
    ["OPT-PERF-DATA-03", :mail_log, [:created_at, :id]],
    ["OPT-PERF-DATA-03", :broadcast_message, [:created_at]],
    ["OPT-PERF-DATA-04", :timesheet, [:off_duty, :on_duty]],
    ["OPT-PERF-DATA-08", :timesheet_log, [:created_at]],
    ["TR-MODELS-04", :timesheet_log, [:timesheet_id]],
    ["TR-MODELS-04", :person, [:bpguid]],
    ["OPT-PERF-DATA-09", :person, [:geocoding_status]],
    ["OPT-PERF-DATA-09", :person_status, [:created_at]],
    ["OPT-PERF-DATA-09", :person_photo, [:status, :created_at]],
    ["OPT-PERF-DATA-10", :person_asset, [:checked_out]]
  ].freeze

  test "every read-path index is present" do
    connection = ActiveRecord::Base.connection

    missing = INDEXES.reject { |_, table, columns| connection.index_exists?(table, columns) }

    assert_empty missing.map { |id, table, columns| "#{id}: #{table} #{columns.inspect}" }
  end

  test "the event-only action_logs index gave way to its (event, created_at) extension" do
    assert_not ActiveRecord::Base.connection.index_name_exists?(:action_logs, "action_logs_event"),
               "OPT-PERF-DATA-02: action_logs_event is the prefix of (event, created_at) and should be gone."
  end
end
