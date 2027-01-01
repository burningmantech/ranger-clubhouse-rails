# frozen_string_literal: true

module Scheduling
  # The Slots page's writes: each keeps the thru-signup vehicle authorizations
  # (VehicleEligibility.sync_slots) in the same transaction as the slot change.
  # The acting person is Current.person, read inline as the slot store does.
  module SlotChanges
    # Saves +attributes+ onto +slot+; true when it saved. The authorizations
    # are synced only when active, position or year changed.
    def self.update(slot, attributes)
      Slot.transaction do
        next false unless slot.update(attributes)

        if slot.saved_change_to_active? || slot.saved_change_to_position_id? || slot.saved_change_to_begins_year?
          VehicleEligibility.sync_slots([slot.id], authorized_by_id: Current.person&.id)
        end
        true
      end
    end

    def self.destroy(slots)
      slot_ids = slots.map(&:id)
      Slot.transaction do
        slots.each(&:destroy!)
        VehicleEligibility.sync_slots(slot_ids, authorized_by_id: Current.person&.id)
      end
    end

    # Sets active on +slot_ids+ and returns how many rows changed. Each slot is
    # saved on its own so it writes its slot-update row and, once committed,
    # purges its trainers' role sets. update_attribute: only the flag changes,
    # so a slot that a newer rule would refuse still switches with the rest.
    def self.set_active(slot_ids, active)
      Slot.transaction do
        changed = Slot.where(id: slot_ids).where.not(active:).to_a
        changed.each { |slot| slot.update_attribute(:active, active) }
        VehicleEligibility.sync_slots(slot_ids, authorized_by_id: Current.person&.id)
        changed.size
      end
    end
  end
end
