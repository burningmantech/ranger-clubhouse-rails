# frozen_string_literal: true

require "test_helper"

# A blocked applicant may read Available Sign-Ups but not sign up; anyone else
# with a blocker is still sent back to their schedule.
class Me::AvailableSignUpsBlockedApplicantTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TrainingSlotTestHelper

  setup do
    @training = Position.find_or_create_by!(id: Position::TRAINING) do |position|
      position.title = "In-Person Training"
      position.type = Position::TYPE_TRAINING
      position.active = true
    end
    @applicant = person(:alpha_ranger)
    PersonPosition.find_or_create_by!(person: @applicant, position: @training)
  end

  test "a blocked applicant reads the index and a position's shifts without sign-up buttons" do
    travel_to Time.zone.local(Current.year, 7, 1, 12) do
      slot = create_slot(@training, begins: 40.days.from_now, description: "Reno - Full Day")
      held = create_slot(@training, begins: 50.days.from_now, description: "Oakland - Full Day")
      sign_up(@applicant, held)
      sign_in_as(@applicant)

      get me_available_sign_up_path
      assert_response :success
      assert_select "[role=alert] li", text: /Online Course/
      assert_select "a[href=?]", me_available_sign_up_position_path(@training.id, year: Current.year)
      # The banner lists their real blockers; the row repeats none of them.
      assert_no_match "Complete the Online Course to sign up", response.body

      get me_available_sign_up_position_path(@training.id)
      assert_response :success
      assert_select "[role=alert] li", text: /Online Course/
      assert_select "turbo-frame#slot_#{slot.id}", text: /Reno - Full Day/
      assert_select "turbo-frame#slot_#{held.id} a", text: /Remove from Schedule/
      assert_no_match "Add to Schedule", response.body
      # Their own open items head the page, so the Ranger-only course callout stays off.
      assert_select "h2", text: "Online Course Required", count: 0
      assert_select "[role=heading]", text: "Upcoming Shifts (2 shifts)"

      post me_available_sign_up_slot_path(position_id: @training.id, slot_id: slot.id), as: :turbo_stream
      assert_redirected_to me_schedule_path(year: Current.year)
      assert_not PersonSlot.exists?(person_id: @applicant.id, slot_id: slot.id)

      # Dropping a shift they hold stays open to them.
      delete me_available_sign_up_slot_path(position_id: @training.id, slot_id: held.id), as: :turbo_stream
      assert_response :success
      assert_not PersonSlot.exists?(person_id: @applicant.id, slot_id: held.id)
      assert_no_match "Add to Schedule", response.body
    end
  end

  test "a blocked Ranger is still redirected to the schedule" do
    ranger = person(:active_ranger)
    ranger.update!(callsign_approved: false)
    sign_in_as(ranger)

    get me_available_sign_up_path

    assert_redirected_to me_schedule_path(year: Current.year)
  end
end
