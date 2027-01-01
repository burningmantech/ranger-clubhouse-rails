# frozen_string_literal: true

# Takes the personal detail out of a copy of the Clubhouse database, so a copy
# can be handed to a developer or used for training.
#
# What a redacted copy loses: every address, phone number and email address
# (PERSON_DETAILS, the email rewrite, team and position addresses); every
# password, so nobody signs in to a copy with the one they use on the real
# Clubhouse; the notes and reasons written about people (BLANKED_COLUMNS,
# trainee and mentor notes); the tables in EMPTIED_TABLES and every message;
# every log row but the sign-up history, and where each of those was made
# from; the names and addresses on tickets; every service credential.
#
# What it keeps, on purpose: callsigns, legal first and last names, gender
# identity and pronouns (KEPT_COLUMNS), statuses, positions, schedules,
# timesheets, awards and certifications, sign-in times, and the photos unless
# super_redact. A redacted copy is still personal data.
#
# Run this against a copy. Run against the real database it would destroy it.
class RedactDatabase
  # What everybody's details become. Addresses and phone numbers are replaced
  # rather than emptied, so pages that show them still have something to show.
  PERSON_DETAILS = {
    alt_phone: "+17755550100",
    apt: "",
    bpguid: "DEAD-BEEF",
    camp_location: "D-Lot",
    city: "Springfield",
    country: "US",
    emergency_contact: "On-playa: John Smith (father), camped at 3:45 and G. " \
                       "Off-playa: Jane Smith (mother), phone 123-456-7890, email jane@noemail.none",
    employee_id: nil,
    geocoding_status: "none",
    home_phone: "+17755550100",
    known_pnvs: "",
    known_rangers: "",
    latitude: nil,
    lms_id: "",
    lms_username: "",
    longitude: nil,
    mi: "",
    on_site: false,
    preferred_name: "",
    sfuid: "",
    sms_code: "",
    sms_number: "",
    state: "NT",
    street1: "123 Any St.",
    street2: "",
    vehicle_blacklisted: false,
    zip: "99999"
  }.freeze

  # Everyone gets this password when the copy is redacted down to the bone. Any
  # other copy gives everyone one nobody holds: only an account given its own
  # afterwards (the training server's practice accounts) can sign in.
  SUPER_REDACT_PASSWORD = "abcdef"

  # What was written about a person, emptied where the rows themselves stay.
  BLANKED_COLUMNS = {
    Bmid => { notes: "" },
    HandleReservation => { reason: "" },
    PersonAward => { notes: "" },
    PersonCertification => { card_number: "", notes: "" },
    PersonPhoto => { reject_message: nil, reject_reasons: nil },
    PersonStatus => { reason: "" },
    PersonSwag => { notes: "" },
    Provision => { comments: "" },
    Timesheet => { signin_force_reason: "" },
    TimesheetLog => { message: nil },
    TimesheetNote => { note: "" }
  }.freeze

  # Columns whose names look personal that every copy keeps, and why.
  # test/lib/redact_database_test.rb fails on a new one that is neither
  # redacted nor named here.
  KEPT_COLUMNS = {
    "action_logs.data" => "the sign-up history's shift and reason, written by the Clubhouse",
    "action_logs.message" => "the sign-up history's shift and reason, written by the Clubhouse",
    "asset.notes" => "about the equipment",
    "asset_group.notes" => "about the equipment",
    "person.callsign_pronounce" => "how a callsign is said",
    "person.first_name" => "legal names stay (owner, 2026-12-31)",
    "person.gender_custom" => "gender identity stays (owner, 2026-12-31)",
    "person.gender_identity" => "gender identity stays (owner, 2026-12-31)",
    "person.last_name" => "legal names stay (owner, 2026-12-31)",
    "person.pronouns" => "pronouns stay (owner, 2026-12-31)",
    "person.pronouns_custom" => "pronouns stay (owner, 2026-12-31)",
    "person_on_site.reason" => "manual or automatic, nothing written"
  }.freeze

  # Emptied outright: either no one needs them in a copy, or what they hold is
  # too personal to keep. Names that do not exist here are skipped.
  EMPTIED_TABLES = %w[
    access_document_changes
    bmid_export
    broadcast
    broadcast_message
    bug_report
    contact_log
    email_history
    email_suppression
    error_logs
    leadership_member
    legacy_log
    mail_log
    manual_review
    mentee_status
    motd
    oauth_client
    oauth_code
    online_course
    person_agreement
    person_authorization
    person_banner
    person_event
    person_intake
    person_intake_note
    person_mentoring_note
    person_motd
    person_page_visit
    person_passkey
    person_pog
    prospective_application
    prospective_application_log
    prospective_application_note
    request_log
    sessions
    survey
    survey_answer
    survey_question
    telescope_entries
    telescope_entries_tags
    telescope_monitoring
    timesheet_missing
    timesheet_missing_note
    trainee_note
    vehicle
  ].freeze

  # Also emptied when nothing at all is to be kept. The photos go, so the file
  # records that point at them go with them.
  SUPER_REDACT_TABLES = %w[
    person_photo
    active_storage_attachments
    active_storage_blobs
    active_storage_variant_records
  ].freeze

  SUPER_REDACT_ONLY_TABLES = %w[access_document bmid provision].freeze

  # The mailing address every ticket and pass ends up with.
  DOCUMENT_ADDRESS = {
    street1: "1 Main St",
    street2: "",
    city: "Springfield",
    state: "NT",
    postal_code: "99999"
  }.freeze

  # How a copy is set up once it is redacted: nothing reaches the outside world,
  # and the parts of the Clubhouse a developer needs are switched on.
  DEFAULT_SETTINGS = {
    Setting::ALLOW_SIGNUPS_WITHOUT_PHOTO => "true",
    Setting::AUDITOR_REGISTRATION_ENABLED => "false",
    Setting::BROADCAST_CLUBHOUSE_NOTIFY => "false",
    Setting::BROADCAST_CLUBHOUSE_SANDBOX => "true",
    Setting::BROADCAST_MAIL_SANDBOX => "true",
    Setting::BROADCAST_MAIL_TEST_ADDRESS => "",
    Setting::BROADCAST_SMS_SANDBOX => "true",
    # A copy is not the real Clubhouse, and its page views are not the real one's.
    Setting::GOOGLE_ANALYTICS_ID => "",
    # Browser-visible, not credentials, so clear_credentials leaves them alone; a
    # copy must not carry production's Maps key or Map ID.
    Setting::GOOGLE_MAPS_BROWSER_KEY => "",
    Setting::GOOGLE_MAPS_MAP_ID => "",
    Setting::HQ_WINDOW_INTERFACE_ENABLED => "true",
    Setting::MEAL_INFO_AVAILABLE => "true",
    Setting::ONLINE_COURSE_ENABLED => "false",
    Setting::RADIO_INFO_AVAILABLE => "true",
    Setting::TICKETING_PERIOD => "offseason",
    Setting::TIMESHEET_CORRECTION_ENABLE => "true",
    Setting::VOLUNTEER_APPLICATION_ENABLED => "false"
  }.freeze

  # Two accounts the training material walks people through, given back the
  # detail those pages are meant to show.
  TRAINING_PEOPLE = {
    "Safety Phil" => { camp_location: "DPW Ghetto" },
    "keeper" => { emergency_contact: "Morticia Addams (Mother), Gomez Addams (Father)\nPhone: +1-415-865-3800" }
  }.freeze

  class << self
    # @param super_redact [Boolean] also clear tickets, provisions, badges and
    #   photos, and give everybody the same known password
    def execute(super_redact: false)
      redact_people(super_redact)
      redact_training_notes
      blank_written_columns
      redact_timesheet_log_data
      redact_team_addresses
      empty_tables(super_redact)
      redact_documents(super_redact)
      empty_message_archives
      empty_queue_tables
      clear_credentials
      apply_default_settings
      close_on_site_histories
    end

    # Used by the training-database build as well, which sets its own handful of
    # settings straight after the redaction.
    def write_settings(values)
      known = Setting.where(name: values.keys).pluck(:name)
      values.slice(*known).each { |name, value| Setting.where(name:).update_all(value:) }

      missing = values.except(*known)
      Setting.insert_all(missing.map { |name, value| { name:, value: } }) if missing.any?
    end

    # What the server the copy was taken from had in hand: jobs with their
    # arguments, the errors of the ones that failed, and the last day's live
    # updates. Emptied and never dropped: no server starts without these tables.
    #
    # Used by the training-database build as well, once it has wound its copy
    # back: those saves may have queued jobs of their own.
    def empty_queue_tables
      connection.disable_referential_integrity do
        connection.tables.grep(TrainingDatabase::QUEUE_TABLES).each { |table| connection.truncate(table) }
      end
    end

    private

    def redact_people(super_redact)
      Person.update_all(PERSON_DETAILS)
      password = super_redact ? SUPER_REDACT_PASSWORD : SecureRandom.base58(32)
      Person.update_all(password: Person.new.tap { |p| p.password = password }.password)

      # An address no one can reach, and one that stays the same each time the
      # copy is rebuilt so a tester can guess it from the callsign. The name is
      # cut short first: the column holds fifty characters, and what follows it
      # has to fit as well.
      Person.where(status: [Person::ACTIVE, Person::INACTIVE])
            .update_all("email = concat(substring(callsign_normalized, 1, 38), '@nomail.none')")
      Person.where.not(status: [Person::ACTIVE, Person::INACTIVE])
            .update_all("email = concat(substring(callsign_normalized, 1, 37 - length(id)), '-', id, '@nomail.none')")

      TRAINING_PEOPLE.each do |callsign, details|
        Person.where(callsign_normalized: WordUtils.normalize_word(callsign)).update_all(details)
      end
    end

    def redact_training_notes
      TraineeStatus.update_all(notes: "", rank: nil)
      # What a mentor wrote about the person they were mentoring, which is the
      # same kind of writing as the training notes above.
      PersonMentor.update_all(notes: "")
      # Only the sign-up history is kept, which on a real database means removing
      # nearly three million rows. In batches, so it does not ask the server to
      # hold locks on all of them at once.
      ActionLog.where.not(event: %w[person-slot-add person-slot-remove]).in_batches.delete_all
      # The rows that stay still say where each sign-up was made from.
      ActionLog.in_batches.update_all(ip: nil, user_agent: nil)
    end

    def blank_written_columns
      BLANKED_COLUMNS.each { |model, values| model.in_batches.update_all(values) }
    end

    # Groundhog Day's cleanup and the Forced Shift Starts report read whether a
    # sign-in was forced and past which blockers: codes, positions and slots,
    # nothing anybody wrote. The rest of each row's data goes, the force reason
    # with it.
    def redact_timesheet_log_data
      TimesheetLog.where("json_extract(data, '$.forced') is null").in_batches.update_all(data: nil)
      TimesheetLog.where.not(data: nil).find_each do |log|
        log.update_columns(data: log.data.slice("forced", "blockers"))
      end
    end

    # A copy's mail must not reach a real team, so each address is one no one
    # can reach that still reads as an address.
    def redact_team_addresses
      Team.where.not(email: [nil, ""]).update_all("email = concat('team-', id, '@nomail.none')")
      Position.where.not(contact_email: [nil, ""]).update_all("contact_email = concat('position-', id, '@nomail.none')")
    end

    def empty_tables(super_redact)
      tables = EMPTIED_TABLES
      tables += SUPER_REDACT_TABLES + SUPER_REDACT_ONLY_TABLES if super_redact

      connection.disable_referential_integrity do
        tables.each do |table|
          connection.truncate(table) if connection.table_exists?(table)
        end
      end
    end

    def redact_documents(super_redact)
      return if super_redact

      Provision.update_all(status: Provision::AVAILABLE)
      AccessDocument.update_all(comments: "")

      DOCUMENT_ADDRESS.each do |column, value|
        AccessDocument.where.not(column => "").update_all(column => value)
      end

      # A pass for somebody's other half is the one kind that carries a name.
      AccessDocument.where(type: AccessDocument::SAPSO).update_all("name = concat('SAP Name #', id)")
      AccessDocument.where.not(type: AccessDocument::SAPSO).update_all(name: "")
    end

    # Every Clubhouse message is somebody's private conversation. A copy taken
    # before MergePersonMessageArchives ran still keeps them in a table per
    # year as well, so the prefix is matched rather than the one table named.
    def empty_message_archives
      connection.disable_referential_integrity do
        connection.tables.grep(/\Aperson_message/).each { |table| connection.truncate(table) }
      end
    end

    def clear_credentials
      names = Setting::DESCRIPTIONS.select { |_name, description| description[:is_credential] }.keys
      Setting.where(name: names).update_all(value: "")
    end

    def apply_default_settings
      write_settings(DEFAULT_SETTINGS.merge(Setting::DATABASE_CREATED_ON => Time.current.to_fs(:db)))
    end

    # PERSON_DETAILS marks everyone off site with update_all, which skips
    # Person's hook. Run last, so a copy too old to have the log has had its
    # personal detail taken out before this finds the table missing. On the real
    # clock, not Current.time: a pinned Groundhog Day time can fall before rows
    # already in the log, and the closing row has to come last.
    def close_on_site_histories
      PersonOnSite.reconcile(at: Time.zone.now)
    end


    def connection
      ActiveRecord::Base.connection
    end
  end
end
