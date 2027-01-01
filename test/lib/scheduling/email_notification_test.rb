# frozen_string_literal: true

require "test_helper"

# Which sign-up changes queue the lead trainers' email.
class Scheduling::EmailNotificationTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers
  include TrainingSlotTestHelper

  YEAR = 2026
  ADDED = TrainerRosterChangeJob::ADDED

  setup do
    travel_to Time.zone.local(YEAR, 8, 1, 12, 0, 0)
    Current.reset
    Current.person = person(:retired_ranger)

    @dirt = Position.create!(id: Position::TRAINING, title: "Training", type: Position::TYPE_TRAINING, active: true)
    trainer = Position.create!(id: Position::TRAINER, title: "Trainer", type: Position::TYPE_TRAINING, active: true)

    begins = Time.zone.local(YEAR, 8, 8, 9, 0, 0)
    @session = create_slot(@dirt, begins:, description: "Bright Eyes")
    @trainer_slot = create_slot(trainer, begins:, description: "Bright Eyes")

    @lead = person(:active_ranger)
    @trainer = person(:inactive_ranger)
    sign_up(@lead, @trainer_slot)
    @lead_row = TrainerStatus.create!(person_id: @lead.id, slot_id: @session.id, trainer_slot_id: @trainer_slot.id,
                                      status: TrainerStatus::STATUS_PENDING, is_lead: true)
  end

  teardown do
    Current.reset
    travel_back
  end

  test "a trainer slot change on a led session queues the email with the actor" do
    assert_enqueued_with(job: TrainerRosterChangeJob,
                         args: [@session, @trainer_slot, @trainer.id, ADDED, Current.person.id, nil]) do
      notify(@trainer_slot, @trainer)
    end
  end

  test "a session with no lead queues nothing" do
    @lead_row.update!(is_lead: false)

    assert_no_enqueued_jobs(only: TrainerRosterChangeJob) { notify(@trainer_slot, @trainer) }
  end

  test "the only lead changing queues nothing" do
    assert_no_enqueued_jobs(only: TrainerRosterChangeJob) { notify(@trainer_slot, @lead) }
  end

  test "a trainee joining the session itself queues nothing" do
    assert_no_enqueued_jobs(only: TrainerRosterChangeJob) { notify(@session, @trainer) }
  end

  test "an ended session queues nothing" do
    travel_to Time.zone.local(YEAR, 8, 10, 12, 0, 0)

    assert_no_enqueued_jobs(only: TrainerRosterChangeJob) { notify(@trainer_slot, @trainer) }
  end

  test "the last person leaving a shift alerts its team, unless the shift has ended" do
    slot = create_slot(positions(:ood_position), begins: 1.hour.ago, description: "Day")
    slot.position.update_columns(alert_when_becomes_empty: true)
    Setting.find_or_create_by(name: Setting::EVENT_MANAGEMENT_ON_PLAYA_ENABLED).update!(value: "true")

    assert_enqueued_jobs(1, only: AlertWhenSignUpsEmptyJob) do
      Scheduling::EmailNotification.handle_empty_signups_alerts(slot, @lead.id)
    end
    travel 3.days
    assert_no_enqueued_jobs(only: AlertWhenSignUpsEmptyJob) do
      Scheduling::EmailNotification.handle_empty_signups_alerts(slot, @lead.id)
    end
  end

  test "the last trainer leaving alerts once for each trainee slot that has sign-ups" do
    @trainer_slot.position.update_columns(alert_when_no_trainers: true)
    @trainer_slot.update_columns(signed_up: 0)
    empty = create_slot(@dirt, begins: Time.zone.local(YEAR, 8, 9, 9, 0, 0), description: "Empty")
    full = create_slot(@dirt, begins: Time.zone.local(YEAR, 8, 10, 9, 0, 0), description: "Full")
    second = create_slot(@dirt, begins: Time.zone.local(YEAR, 8, 11, 9, 0, 0), description: "Second")
    empty.update_columns(trainer_slot_id: @trainer_slot.id, signed_up: 0)
    full.update_columns(trainer_slot_id: @trainer_slot.id, signed_up: 3)
    second.update_columns(trainer_slot_id: @trainer_slot.id, signed_up: 1)

    assert_enqueued_jobs(2, only: AlertWhenSignUpsEmptyJob) do
      Scheduling::EmailNotification.handle_empty_signups_alerts(@trainer_slot.reload, @lead.id)
    end
    trainee_slots = enqueued_jobs.select { |job| job[:job] == AlertWhenSignUpsEmptyJob }
                                 .map { |job| ActiveJob::Arguments.deserialize(job[:args]).last }
    assert_equal [full, second].map(&:id).sort, trainee_slots.map(&:id).sort
  end

  test "a trainer removed through Scheduling::Signup queues the email" do
    sign_up(@trainer, @trainer_slot)
    @trainer_slot.update!(signed_up: 2)

    assert_enqueued_with(job: TrainerRosterChangeJob) do
      result = Scheduling::Signup.remove(@trainer, @trainer_slot)
      assert_kind_of Scheduling::Verdict::Removed, result.verdict
    end
  end

  private

  def notify(slot, person)
    Scheduling::EmailNotification.handle_trainer_roster_change(slot, person.id, ADDED)
  end
end
