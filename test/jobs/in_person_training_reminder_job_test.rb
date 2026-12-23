# frozen_string_literal: true

require "test_helper"

class InPersonTrainingReminderJobTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper
  include PersonTestFactory
  include TrainingSlotTestHelper

  YEAR = 2026
  SUMMARY_TO = [EmailAddresses::VOLUNTEER_COORDINATORS_TEAM].freeze

  setup do
    travel_to Time.zone.local(YEAR, 7, 6, 8, 0, 0)
    Current.reset
    Current.person = nil

    @training = Position.create!(id: Position::TRAINING, title: "Training", type: Position::TYPE_TRAINING, active: true)
    @trainer = Position.create!(id: Position::TRAINER, title: "Trainer", type: Position::TYPE_TRAINING, active: true)
    @art = Position.create!(id: Position::GREEN_DOT_TRAINING, title: "Green Dot Training",
                            type: Position::TYPE_TRAINING, active: true)
    @dirt = Position.create!(id: Position::DIRT, title: "Dirt", type: Position::TYPE_FRONTLINE, active: true)
    @shift = slot_for(@dirt)
  end

  teardown { Current.reset }

  test "event-season and multisite shifts call for a reminder, virtual and non-event ones do not" do
    multisite = slot_for(@dirt, venue: Slot::VENUE_MULTISITE)
    virtual = slot_for(@dirt, venue: Slot::VENUE_VIRTUAL)
    non_event = slot_for(@dirt, venue: Slot::VENUE_NON_EVENT)
    signed_up("Playa", @shift)
    signed_up("Multi", multisite)
    signed_up("Remote", virtual)
    signed_up("Offseason", non_event)

    assert_equal %w[multi@example.com playa@example.com], reminded
  end

  test "a shift that has ended calls for no reminder" do
    signed_up("Finished", slot_for(@dirt, begins: 1.day.ago))
    signed_up("Underway", slot_for(@dirt, begins: 1.hour.ago))

    assert_equal %w[underway@example.com], reminded
  end

  test "a training session is no on-playa shift, though its venue says event season" do
    signed_up("Pupil", slot_for(@art, venue: Slot::VENUE_EVENT_SEASON))
    untyped = Position.create!(title: "Untyped", type: nil, active: true)
    signed_up("Untyped", slot_for(untyped))

    assert_equal %w[untyped@example.com], reminded
  end

  test "someone who passed or taught is not reminded, though their session was deactivated since" do
    session = slot_for(@training, begins: 10.days.ago, venue: Slot::VENUE_NON_EVENT)
    teaching = slot_for(@trainer, begins: 10.days.ago, venue: Slot::VENUE_NON_EVENT)
    graduate = signed_up("Graduate", @shift, session)
    failed = signed_up("Failed", @shift, session)
    teacher = signed_up("Teacher", @shift)
    TraineeStatus.create!(person: graduate, slot: session, status: TraineeStatus::STATUS_PASSED)
    TraineeStatus.create!(person: failed, slot: session, status: TraineeStatus::STATUS_NOT_PASSED)
    TrainerStatus.create!(person: teacher, slot: session, trainer_slot: teaching, status: TrainerStatus::STATUS_ATTENDED)
    session.update!(active: false)

    assert_equal %w[failed@example.com], reminded
  end

  test "an In-Person Training sign-up as a student or a trainer stops the reminder" do
    signed_up("Student", @shift, slot_for(@training, venue: Slot::VENUE_NON_EVENT))
    signed_up("Teacher", @shift, slot_for(@trainer, venue: Slot::VENUE_NON_EVENT))
    signed_up("Neither", @shift)

    assert_equal %w[neither@example.com], reminded
  end

  test "last year's sign-ups and inactive slots count for nothing" do
    last_year = slot_for(@training, begins: Time.zone.local(YEAR - 1, 7, 11, 9), venue: Slot::VENUE_NON_EVENT)
    cancelled = slot_for(@training, venue: Slot::VENUE_NON_EVENT).tap { it.update!(active: false) }
    signed_up("Lapsed", @shift, last_year)
    signed_up("Cancelled", @shift, cancelled)
    signed_up("Past", slot_for(@dirt, begins: Time.zone.local(YEAR - 1, 8, 30, 9)))
    signed_up("Unposted", slot_for(@dirt).tap { it.update!(active: false) })

    assert_equal %w[cancelled@example.com lapsed@example.com], reminded
  end

  test "locked accounts, applicants and others the Clubhouse does not message are left out" do
    skipped = Person::LOCKED_STATUSES + Person::APPLICANT_STATUSES + [Person::AUDITOR, Person::BONKED, Person::PAST_PROSPECTIVE]
    skipped.each_with_index { |status, index| signed_up("Skipped#{index}", @shift, status:) }
    signed_up("Helper", @shift, status: Person::ECHELON)

    assert_equal %w[helper@example.com], reminded
  end

  # The owner's ruling of 2026-12-22: "Email everyone".
  test "someone whose only shift needs no training is reminded too" do
    setup_position = Position.create!(title: "SITE Setup", type: Position::TYPE_OTHER, active: true,
                                      no_training_required: true)
    signed_up("Builder", slot_for(setup_position))

    assert_equal %w[builder@example.com], reminded
  end

  test "only someone signed up for an ART is told it does not count" do
    signed_up("Artful", @shift, slot_for(@art, venue: Slot::VENUE_NON_EVENT))
    signed_up("Plain", @shift)

    bodies = deliveries.to_h { |mail| [mail.to.first, mail.body.to_s] }
    assert_includes bodies.fetch("artful@example.com"), "Your ART does not count as In-Person Training."
    assert_not_includes bodies.fetch("plain@example.com"), "ART"
  end

  test "the Volunteer Coordinators get one list of everyone, however many shifts each holds" do
    signed_up("Zephyr", @shift, slot_for(@dirt))
    signed_up("Anvil", @shift)

    summaries = deliveries.select { |mail| mail.to == SUMMARY_TO }

    assert_equal 1, summaries.size
    assert_equal %w[Anvil Zephyr], summaries.first.body.to_s.scan(/Anvil|Zephyr/)
  end

  test "nothing is sent when nobody needs a reminder" do
    signed_up("Student", @shift, slot_for(@training, venue: Slot::VENUE_NON_EVENT))

    assert_empty deliveries
  end

  private

  def slot_for(position, begins: Time.zone.local(YEAR, 8, 30, 9), **)
    create_slot(position, begins:, **)
  end

  def signed_up(callsign, *slots, status: Person::ACTIVE)
    create_person(callsign, status:).tap { |person| slots.each { |slot| sign_up(person, slot) } }
  end

  def deliveries
    capture_emails { perform_enqueued_jobs { InPersonTrainingReminderJob.perform_now } }
  end

  def reminded
    (deliveries.map(&:to) - [SUMMARY_TO]).flatten.sort
  end
end
