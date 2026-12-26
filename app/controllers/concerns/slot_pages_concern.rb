# frozen_string_literal: true

# Shared year scope and position-page landing for the slot management pages.
module SlotPagesConcern
  extend ActiveSupport::Concern

  private

  # Slots are built ahead for next August, so the slot pages reach one year out.
  def year_ceiling = current_year + 1

  # Turbo drops a redirect's fragment after a form submission, so the row to
  # scroll to rides as a query parameter instead of an anchor.
  def slot_position_path(slot)
    scheduling_slots_position_path(slot.position_id, year: slot.begins_year, slot_id: slot.id)
  end
end
