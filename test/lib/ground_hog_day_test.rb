# frozen_string_literal: true

require "test_helper"

class GroundHogDayTest < ActiveSupport::TestCase
  include EnvTestHelper
  include TimesheetAdminTestHelper # ensure_role
  include TrainingDatabaseTestHelper

  YEAR = 2026
  MOMENT = "#{YEAR}-09-05 18:00:00"

  setup do
    @person = person(:active_ranger)
    @moment = Time.zone.parse(MOMENT)
    @calls = []
  end

  teardown { restore_training_stand_ins }

  test "the training database file is named for its day" do
    assert_equal "training-2025-08-30.sql.gz", GroundHogDay.training_database_dump_name("2025-08-30 18:00:00")
  end

  # A day that cannot be read used to travel on as nothing, and the first thing
  # to notice was the database it had already been written over.
  test "a day that is not a day is refused" do
    ["not a day", "", "2026-13-45"].each do |value|
      assert_raises(DatabaseDump::Error, "#{value.inspect} should be refused") do
        GroundHogDay.parse_moment(value)
      end
    end

    assert_raises(DatabaseDump::Error) { GroundHogDay.build("yesterday") }
    assert_raises(DatabaseDump::Error) { GroundHogDay.training_database_dump_name("yesterday") }
  end

  # The database keeps its times the way the machine tells them, so a year that
  # begins an hour off reaches back into the last evening of the year before.
  test "build keeps what happened in the last hour of the year" do
    credit = PositionCredit.create!(position_id: position.id, description: "Late shift",
                                    credits_per_hour: 1,
                                    start_time: Time.local(YEAR, 12, 31, 23, 30, 0),
                                    end_time: Time.local(YEAR + 1, 1, 1, 1, 0, 0))

    GroundHogDay.build(@moment)

    assert PositionCredit.exists?(credit.id)
  end

  # Both ways of getting this wrong end in the same place: the task says what is
  # missing and stops, rather than showing a stack trace. The drop and the load
  # are stood in for here as everywhere, and the day is one no build was ever
  # made for: a file found in tmp/ would otherwise be loaded over the test database.
  test "reloading says what is missing instead of falling over" do
    stand_in_for_the_reload(@calls)

    assert_raises(DatabaseDump::Error) { GroundHogDay.reload_training_database! }

    with_env(GroundHogDay::ENVIRONMENT_VAR => "1999-01-01 00:00:00", "RANGER_CLUBHOUSE_ENVIRONMENT" => "Training") do
      error = assert_raises(DatabaseDump::Error) { GroundHogDay.reload_training_database! }

      assert_match "tmp/training-1999-01-01.sql.gz", error.message
    end
    assert_empty @calls
  end

  # Split out so a test can stand in for it, which a console can call too.
  test "the drop refuses for itself on a server that is not the training server" do
    with_env("RANGER_CLUBHOUSE_ENVIRONMENT" => "Staging") do
      assert_raises(DatabaseDump::Error) { GroundHogDay.drop_reloadable_tables }
    end
  end

  # The variable alone used to be enough, held back only by a file that is never
  # on a server's disk. A server with no label reads as Development, so the
  # label is not what lets a development machine through.
  test "reloading is refused on any server that is not the training server" do
    ["Staging", "Production", nil].each do |label|
      with_env(GroundHogDay::ENVIRONMENT_VAR => "2025-08-30 18:00:00", "RANGER_CLUBHOUSE_ENVIRONMENT" => label) do
        error = assert_raises(DatabaseDump::Error, "#{label.inspect} should be refused") do
          GroundHogDay.reload_training_database!
        end

        assert_match "not Training", error.message
      end
    end
  end

  test "reloading is refused on the database training is copied from" do
    with_env(GroundHogDay::ENVIRONMENT_VAR => "2025-08-30 18:00:00", "RANGER_CLUBHOUSE_ENVIRONMENT" => "Training",
             "RANGER_DB_CLONE_FROM_DATABASE_NAME" => DatabaseDump.primary_config[:database].to_s) do
      error = assert_raises(DatabaseDump::Error) { GroundHogDay.reload_training_database! }

      assert_match "copied from", error.message
    end
  end

  # Neither key lets a slot go while a trainer's record still points at it, and
  # an asset cannot go before the record of who had it.
  test "build removes later years' trainer records and checked-out assets without tripping a foreign key" do
    session = create_slot(begins: Time.zone.local(YEAR + 1, 6, 1, 9, 0, 0))
    trainers = create_slot(begins: Time.zone.local(YEAR + 1, 6, 1, 9, 0, 0))
    earlier = create_slot(begins: Time.zone.local(YEAR, 6, 1, 9, 0, 0))
    TrainerStatus.insert_all!([
      { person_id: @person.id, slot_id: session.id, trainer_slot_id: trainers.id },
      { person_id: person(:echelon_ranger).id, slot_id: earlier.id, trainer_slot_id: trainers.id }
    ])
    asset_id = Asset.insert!({ barcode: "GHD-1", description: "Radio", year: YEAR + 1,
                               created_at: Time.local(YEAR + 1, 8, 1) }).rows.dig(0, 0) || Asset.maximum(:id)
    PersonAsset.insert_all!([{ person_id: @person.id, asset_id:, checked_out: Time.local(YEAR + 1, 8, 20) }])

    GroundHogDay.build(@moment)

    assert_not Slot.exists?(session.id)
    assert_not Slot.exists?(trainers.id)
    assert_empty TrainerStatus.where(trainer_slot_id: trainers.id)
    assert_not Asset.exists?(asset_id)
  end

  test "on S3 the reload downloads this deploy's dump before it drops anything, and marks the database last" do
    use_stubbed_s3(get_object: { body: "the dump" })
    stand_in_for_the_reload(@calls)

    training_server { GroundHogDay.reload_training_database! }

    assert_equal %i[drop_tables load], @calls
    assert_equal training_stamp, training_marker
  end

  test "a dump that cannot be downloaded leaves the tables alone" do
    use_stubbed_s3(get_object: "NoSuchKey")
    stand_in_for_the_reload(@calls)

    error = assert_raises(DatabaseDump::Error) { training_server { GroundHogDay.reload_training_database! } }

    assert_match "Nothing was changed", error.message
    assert_empty @calls
  end

  test "a load that stops half way leaves the database unmarked" do
    use_stubbed_s3(get_object: { body: "the dump" })
    stand_in_for_the_reload(@calls, load_fails: true)

    assert_raises(DatabaseDump::Error) { training_server { GroundHogDay.reload_training_database! } }

    assert_equal %i[drop_tables load], @calls
    assert_nil training_marker
  end

  test "every setting it turns on is one the Clubhouse knows" do
    assert_empty GroundHogDay::TRUE_SETTINGS - Setting::DESCRIPTIONS.keys
  end

  # A shift that had not started when we stopped never happened.
  test "build removes shifts that were still to come" do
    later = create_timesheet(on_duty: @moment + 2.hours, off_duty: @moment + 4.hours)

    GroundHogDay.build(@moment)

    assert_not Timesheet.exists?(later.id)
  end

  # Somebody who was on shift at that moment is still on shift, which is what
  # makes the sign-out pages worth practising on.
  test "build leaves a Ranger who was on shift still on it" do
    entry = create_timesheet(on_duty: @moment - 2.hours, off_duty: @moment + 2.hours)

    GroundHogDay.build(@moment)
    entry.reload

    assert_nil entry.off_duty
    assert_equal Timesheet::STATUS_UNVERIFIED, entry.review_status
  end

  test "build reopens the first half of a split shift across the moment and clears its link" do
    first = create_timesheet(on_duty: @moment - 2.hours, off_duty: @moment + 1.hour)
    second = create_timesheet(on_duty: @moment + 1.hour, off_duty: @moment + 3.hours)
    second.update_column(:previous_timesheet_id, first.id)
    first.update_column(:next_timesheet_id, second.id)

    GroundHogDay.build(@moment)

    assert Timesheet.exists?(first.id)
    assert_not Timesheet.exists?(second.id)
    first.reload
    assert_nil first.off_duty
    assert_nil first.next_timesheet_id
  end

  test "build removes shifts scheduled for later years" do
    this_year = create_slot(begins: Time.zone.local(YEAR, 8, 25, 9, 0, 0))
    next_year = create_slot(begins: Time.zone.local(YEAR + 1, 8, 25, 9, 0, 0))
    PersonSlot.create!(person_id: @person.id, slot_id: next_year.id)

    GroundHogDay.build(@moment)

    assert Slot.exists?(this_year.id)
    assert_not Slot.exists?(next_year.id)
    assert_empty PersonSlot.where(slot_id: next_year.id)
  end

  test "build marks the people who were there as on site and grants training agreements" do
    PersonAgreement.delete_all
    create_timesheet(on_duty: @moment - 2.days, off_duty: @moment - 2.days + 4.hours)
    event_only = person(:retired_ranger)
    PersonEvent.create!(person_id: event_only.id, year: YEAR)

    GroundHogDay.build(@moment)

    assert @person.reload.on_site
    assert_not event_only.reload.on_site

    behavioral = PersonAgreement.find_by!(person_id: @person.id,
                                          agreement_tag: Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG,
                                          year: PersonAgreement::LIFETIME_YEAR)
    assert_nil behavioral.signed_at
    assert_nil behavioral.signed_by_id
    assert_nil behavioral.agreement_version
    assert_nil PersonAgreement.find_by(person_id: event_only.id,
                                       agreement_tag: Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG,
                                       year: PersonAgreement::LIFETIME_YEAR)

    [@person, event_only].each do |p|
      [Document::MOTORPOOL_POLICY_TAG, Document::RADIO_CHECKOUT_AGREEMENT_TAG].each do |tag|
        row = PersonAgreement.find_by!(person_id: p.id, agreement_tag: tag, year: YEAR)
        assert_nil row.signed_at
        assert_nil row.signed_by_id
        assert_nil row.agreement_version
      end
    end
  end

  # put_people_on_site marks people on site with update_all, which skips
  # Person's hook, so build closes the gap itself: rows after the moment go, and
  # each history it keeps ends on the flag the copy now holds.
  test "build keeps the on-site log up to the moment and ends each history on the flag it leaves" do
    create_timesheet(on_duty: @moment - 2.days, off_duty: @moment - 2.days + 4.hours) # @person was there
    left = person(:retired_ranger)    # not there, yet the log still ends on site
    settled = person(:echelon_ranger) # not there, and the log already ends off site
    kept = log_on_site(@person, PersonOnSite::OFF_SITE, @moment - 1.day)
    later = log_on_site(@person, PersonOnSite::ON_SITE, @moment + 1.hour)
    log_on_site(left, PersonOnSite::ON_SITE, @moment - 3.days)
    log_on_site(settled, PersonOnSite::OFF_SITE, @moment - 3.days)

    assert_no_difference -> { PersonOnSite.where(person: settled).count } do
      GroundHogDay.build(@moment)
    end

    assert PersonOnSite.exists?(kept.id)
    assert_not PersonOnSite.exists?(later.id)
    newest = PersonOnSite.history_for(@person).first
    assert_equal [PersonOnSite::ON_SITE, @moment, nil], [newest.action, newest.created_at, newest.creator_person_id]
    assert_equal PersonOnSite::OFF_SITE, PersonOnSite.history_for(left).first.action

    # Every history ends on its person's flag, and no one on site is without one.
    latest = PersonOnSite.order(:created_at, :id).pluck(:person_id, :action).to_h
    Person.where(id: latest.keys).find_each do |person|
      assert_equal person.on_site, latest[person.id] == PersonOnSite::ON_SITE, person.callsign
    end
    assert_empty Person.where(on_site: true).where.not(id: latest.keys).pluck(:callsign)
  end

  test "build gives someone it puts on site with no history an on-site row at the moment" do
    create_timesheet(on_duty: @moment - 2.days, off_duty: @moment - 2.days + 4.hours)

    GroundHogDay.build(@moment)

    assert_equal [[PersonOnSite::ON_SITE, @moment]], PersonOnSite.where(person: @person).pluck(:action, :created_at)
  end

  test "build leaves an announcement saying which day it is" do
    GroundHogDay.build(@moment)

    announcement = Motd.order(:id).last

    assert_match "Welcome to Saturday, September 5, 2026", announcement.subject
    assert announcement.for_rangers
  end

  test "build puts the Clubhouse into event mode with nothing able to reach anybody" do
    GroundHogDay.build(@moment)

    assert_equal "event", Setting.get_value(Setting::DASHBOARD_PERIOD)
    assert Setting.get_value(Setting::BROADCAST_MAIL_SANDBOX)
    assert Setting.get_value(Setting::EVENT_MANAGEMENT_ON_PLAYA_ENABLED)
  end

  test "build syncs vehicle authorizations for that year with no actor" do
    PersonAuthorization.delete_all
    team = teams(:council_cadre)
    team.update_columns(active: true, mvr_eligible: true)
    PersonTeam.find_or_create_by!(person: @person, team:)

    GroundHogDay.build(@moment)

    row = PersonAuthorization.find_by(
      person_id: @person.id,
      year: YEAR,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::THRU_TEAM,
      entity_id: team.id
    )
    assert_not_nil row
    assert_nil row.authorized_by_id
  end

  # Everybody active is passed, so training can be practised from any account.
  test "train_actives signs up and passes every active Ranger" do
    Position.create!(id: Position::TRAINING, title: "Training", type: Position::TYPE_TRAINING, active: true)
    ensure_role(Role::EVENT_MANAGEMENT_ON_PLAYA, "Event Management On Playa")
    expected = Person.where(status: Person::ACTIVE).count

    slot = GroundHogDay.train_actives(YEAR)

    assert_equal expected, slot.signed_up
    assert_equal expected, PersonSlot.where(slot_id: slot.id).count
    trainee_status = TraineeStatus.find_by(slot_id: slot.id, person_id: @person.id)
    assert_equal TraineeStatus::STATUS_PASSED, trainee_status.status
    assert PersonRole.exists?(person_id: @person.id, role_id: Role::EVENT_MANAGEMENT_ON_PLAYA)
  end

  private

  def position
    @position ||= positions(:ood_position)
  end

  def create_timesheet(on_duty:, off_duty:)
    Timesheet.create!(person_id: @person.id, position_id: position.id,
                      on_duty: on_duty, off_duty: off_duty, additional_notes: "test entry")
  end

  def log_on_site(person, action, created_at)
    PersonOnSite.create!(person:, action:, created_at:)
  end

  def create_slot(begins:)
    Slot.create!(active: true, description: "Test shift", position_id: position.id,
                 begins: begins, ends: begins + 4.hours, max: 10, min: 1)
  end

  def training_server(&)
    with_env(GroundHogDay::ENVIRONMENT_VAR => MOMENT, "RANGER_CLUBHOUSE_ENVIRONMENT" => "Training",
             TrainingDatabase::STAMP_VAR => training_stamp, &)
  end
end
