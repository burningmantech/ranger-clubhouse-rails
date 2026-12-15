# frozen_string_literal: true

require "application_system_test_case"

class Scheduling::SlotFormTest < ApplicationSystemTestCase
  include TimesheetAdminTestHelper # ensure_role / grant_role

  setup do
    ensure_role(Role::EDIT_SLOTS, "Edit Slots")
    @editor = person(:active_ranger)
    grant_role(@editor, Role::EDIT_SLOTS)

    @parent_position = Position.create!(title: "Trainer Cadre", active: true)
    @child_position = Position.create!(title: "Trainee Crew", active: true,
                                       parent_position_id: @parent_position.id)
    @trainer_slot = Slot.create!(
      position: @parent_position,
      begins: Time.zone.local(Current.year, 8, 25, 6, 45),
      ends: Time.zone.local(Current.year, 8, 25, 12, 0),
      max: 10,
      description: "Trainer Shift",
      active: true
    )

    sign_in(@editor)
  end

  test "choosing a child position swaps in the multiplier select without losing typed fields" do
    visit scheduling_new_slot_path(year: Current.year)

    assert_selector "turbo-frame#slot-link-options", text: /not a child position/

    fill_in "Description", with: "Keep This Description"
    select @child_position.title, from: "Position"

    assert_selector "turbo-frame#slot-link-options select[name='slot[trainer_slot_id]'] option",
                    text: /Trainer Shift/, wait: 5
    assert_equal "Keep This Description", find_field("Description").value
  end
end
