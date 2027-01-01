# frozen_string_literal: true

require "test_helper"

# The Slots page's writes, called without a request: each keeps the thru-signup
# vehicle authorizations in step, signed by Current.person.
class Scheduling::SlotChangesTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers
  include CacheTestHelper

  setup do
    travel_to Time.zone.local(2026, 7, 1, 12, 0, 0)
    Current.reset
    @editor = person(:active_ranger)
    Current.person = @editor
    @position = positions(:ood_position)
    @position.update_columns(active: true, mvr_signup_eligible: true)
    @ranger = person(:echelon_ranger)
  end

  teardown do
    Current.reset
    travel_back
  end

  def create_slot(active:, begins: "2026-08-25 06:45")
    slot = Slot.create!(position_id: @position.id, begins:, ends: Time.zone.parse(begins) + 5.hours,
                        max: 10, description: "Morning", active:)
    PersonSlot.create!(person: @ranger, slot:)
    slot
  end

  def authorization(slot)
    PersonAuthorization.find_by(person_id: @ranger.id, entity_id: slot.id,
                                authorized_thru: PersonAuthorization::THRU_SIGNUP)
  end

  test "update saves and syncs when the slot is switched on" do
    slot = create_slot(active: false)

    assert Scheduling::SlotChanges.update(slot, { active: true })

    assert slot.reload.active
    assert_equal @editor.id, authorization(slot).authorized_by_id
  end

  test "update returns false and syncs nothing when the slot does not save" do
    slot = create_slot(active: false)

    assert_not Scheduling::SlotChanges.update(slot, { active: true, ends: "2026-08-25 01:00" })

    assert_not slot.reload.active
    assert_nil authorization(slot)
  end

  test "destroy deletes the slots and their authorizations" do
    slots = [create_slot(active: true), create_slot(active: true, begins: "2026-08-26 06:45")]
    VehicleEligibility.sync_slots(slots.map(&:id), authorized_by_id: @editor.id)
    assert slots.all? { |slot| authorization(slot) }

    Scheduling::SlotChanges.destroy(slots)

    slots.each do |slot|
      assert_not Slot.exists?(slot.id)
      assert_nil authorization(slot)
    end
  end

  test "set_active switches the slots, syncs them, purges the trainers' role sets and counts the rows" do
    slot = create_slot(active: true)
    trainer = person(:retired_ranger)
    TrainerStatus.create!(person_id: trainer.id, slot_id: slot.id, trainer_slot_id: slot.id,
                          status: TrainerStatus::STATUS_ATTENDED)
    VehicleEligibility.sync_slots([slot.id], authorized_by_id: @editor.id)

    with_cache_store do |cache|
      RoleManager.retrieve(trainer)
      key = RoleManager.cache_key(trainer.id)
      assert cache.exist?(key), "RoleManager did not cache the role set; test cannot prove invalidation"

      assert_equal 1, Scheduling::SlotChanges.set_active([slot.id], false)

      assert_not cache.exist?(key)
    end
    assert_not slot.reload.active
    assert_nil authorization(slot)
  end

  test "set_active writes a slot-update row for each slot it changes, signed by the editor" do
    slots = [create_slot(active: true), create_slot(active: true, begins: "2026-08-26 06:45")]
    already = create_slot(active: false, begins: "2026-08-27 06:45")
    ids = (slots + [already]).map(&:id)

    count = nil
    assert_difference("ActionLog.where(event: 'slot-update').count", 2) do
      count = Scheduling::SlotChanges.set_active(ids, false)
    end

    assert_equal 2, count
    rows = ActionLog.where(event: "slot-update").order(:id).last(2)
    assert_equal slots.map(&:id).sort, rows.map { |row| row.data["id"] }.sort
    assert_equal [@editor.id], rows.map(&:person_id).uniq
    assert_equal [[true, false]], rows.map { |row| row.data["active"] }.uniq
    assert_not Slot.where(id: ids).exists?(active: true)
  end
end
