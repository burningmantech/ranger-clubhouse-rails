# frozen_string_literal: true

require "test_helper"

# The slot write branches slots_controller_test.rb leaves unasserted: an edit
# that moves no sign-up rule leaves the vehicle authorizations alone, the single
# delete's sentence, and Activate All with nothing left to change.
class Scheduling::SlotsWorkflowsTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TimesheetAdminTestHelper # ensure_role / grant_role
  include ActiveSupport::Testing::TimeHelpers

  setup do
    travel_to Time.zone.local(2026, 7, 1, 12, 0, 0)
    Current.reset
    @editor = person(:active_ranger)
    ensure_role(Role::EDIT_SLOTS, "Edit Slots")
    grant_role(@editor, Role::EDIT_SLOTS)
    @position = positions(:ood_position)
    @position.update_columns(active: true, mvr_signup_eligible: true)
    @slot = Slot.create!(position_id: @position.id, begins: "2026-08-25 06:45", ends: "2026-08-25 12:00",
                         max: 10, description: "Morning", active: true)
    @ranger = person(:echelon_ranger)
    PersonSlot.create!(person: @ranger, slot: @slot)
    sign_in_as(@editor)
  end

  teardown do
    Current.reset
    travel_back
  end

  test "an edit that leaves active, position and year alone does not sync the authorizations" do
    patch scheduling_slot_path(@slot), params: { slot: { description: "Renamed" } }

    assert_equal "Slot updated.", flash[:success]
    assert_equal "Renamed", @slot.reload.description
    assert_not PersonAuthorization.exists?(person_id: @ranger.id, entity_id: @slot.id,
                                           authorized_thru: PersonAuthorization::THRU_SIGNUP)
  end

  test "deleting a slot says so" do
    delete scheduling_slot_path(@slot, year: 2026)

    assert_redirected_to scheduling_slots_position_path(@position.id, year: 2026)
    assert_equal "Slot deleted.", flash[:success]
    assert_not Slot.exists?(@slot.id)
  end

  test "activating all when every slot is already active changes nothing" do
    post scheduling_slots_position_active_path(@position.id, active: 1, year: 2026)

    assert_redirected_to scheduling_slots_position_path(@position.id, year: 2026)
    assert_equal "0 slots activated.", flash[:success]
    assert_not PersonAuthorization.exists?(person_id: @ranger.id, entity_id: @slot.id,
                                           authorized_thru: PersonAuthorization::THRU_SIGNUP)
  end
end
