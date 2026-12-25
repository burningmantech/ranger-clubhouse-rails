# frozen_string_literal: true

# The person and person_event tables with the agreement flags DropAgreementFlags
# took away, for the migrations that read them. Temporary tables hide the real
# ones from this connection, and leave the test's transaction open where adding
# a column would commit it.
module AgreementFlagTestHelper
  FLAG = "BOOLEAN NOT NULL DEFAULT FALSE"

  FLAGGED_TABLES = {
    "person" => "behavioral_agreement #{FLAG}, PRIMARY KEY (id)",
    "person_event" => <<~SQL.squish
      signed_motorpool_agreement #{FLAG}, signed_personal_vehicle_agreement #{FLAG}, asset_authorized #{FLAG},
      sandman_affidavit #{FLAG}, signed_nda #{FLAG}, PRIMARY KEY (person_id, year)
    SQL
  }.freeze

  def add_agreement_flags
    # Read first, or the app's models would take the temporary columns for theirs.
    [Person, PersonEvent].each(&:columns_hash)

    FLAGGED_TABLES.each do |table, columns|
      Person.connection.execute(
        "CREATE TEMPORARY TABLE `#{table}` (#{columns}) COLLATE utf8mb4_unicode_ci SELECT * FROM `#{table}`"
      )
    end
    reset_flag_columns
  end

  def remove_agreement_flags
    FLAGGED_TABLES.each_key { |table| Person.connection.execute("DROP TEMPORARY TABLE IF EXISTS `#{table}`") }
    reset_flag_columns
  end

  def flag_behavioral(person)
    CreatePersonAgreement::MigrationPerson.where(id: person.id).update_all(behavioral_agreement: true)
  end

  def flag_event(person, year, **flags)
    CreatePersonAgreement::MigrationPersonEvent.insert_all([{ person_id: person.id, year: }])
    CreatePersonAgreement::MigrationPersonEvent.where(person_id: person.id, year:).update_all(flags) if flags.any?
  end

  def log_row(event, person_id:, created_at:, data:, target_person_id: nil)
    CreatePersonAgreement::MigrationActionLog.create!(
      event:,
      person_id:,
      target_person_id:,
      message: "",
      data: data.to_json,
      created_at:
    )
  end

  private

  def reset_flag_columns
    [CreatePersonAgreement::MigrationPerson, CreatePersonAgreement::MigrationPersonEvent].each(&:reset_column_information)
  end
end
