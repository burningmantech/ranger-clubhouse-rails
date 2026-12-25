# frozen_string_literal: true

# The person_event table with the vehicle authorization flags
# DropVehicleAuthorizationFlags took away, for the migrations that read them.
# A temporary table hides the real one from this connection and leaves the
# test's transaction open where adding a column would commit it.
module VehicleFlagTestHelper
  FLAG = "BOOLEAN NOT NULL DEFAULT FALSE"
  FLAG_COLUMNS = <<~SQL.squish
    may_request_stickers #{FLAG}, org_vehicle_insurance #{FLAG}, mvr_eligible #{FLAG},
    PRIMARY KEY (person_id, year)
  SQL

  def add_vehicle_flags
    # Read first, or the app's model would take the temporary columns for its own.
    PersonEvent.columns_hash

    PersonEvent.connection.execute(
      "CREATE TEMPORARY TABLE `person_event` (#{FLAG_COLUMNS}) COLLATE utf8mb4_unicode_ci SELECT * FROM `person_event`"
    )
    reset_vehicle_flag_columns
  end

  def remove_vehicle_flags
    PersonEvent.connection.execute("DROP TEMPORARY TABLE IF EXISTS `person_event`")
    reset_vehicle_flag_columns
  end

  def flag_event(person, year, **flags)
    CreatePersonAuthorization::MigrationPersonEvent.insert_all([{ person_id: person.id, year: }])
    CreatePersonAuthorization::MigrationPersonEvent.where(person_id: person.id, year:).update_all(flags) if flags.any?
  end

  def log_row(event, person_id:, created_at:, data:, target_person_id: nil)
    CreatePersonAuthorization::MigrationActionLog.create!(
      event:,
      person_id:,
      target_person_id:,
      message: "",
      data: data.to_json,
      created_at:
    )
  end

  private

  def reset_vehicle_flag_columns
    CreatePersonAuthorization::MigrationPersonEvent.reset_column_information
  end
end
