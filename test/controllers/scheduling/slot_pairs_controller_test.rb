# frozen_string_literal: true

require "test_helper"

class Scheduling::SlotPairsControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TimesheetAdminTestHelper # ensure_role / grant_role
  include ActiveSupport::Testing::TimeHelpers

  setup do
    travel_to Time.zone.local(2026, 7, 1, 12, 0, 0)
    Current.reset

    @editor = person(:active_ranger)
    @outsider = person(:echelon_ranger)

    ensure_role(Role::EDIT_SLOTS, "Edit Slots")
    ensure_role(Role::MENTOR_INTERFACE, "Mentor")
    grant_role(@editor, Role::EDIT_SLOTS)
    grant_role(@outsider, Role::MENTOR_INTERFACE)

    @gd_training = Position.create!(id: Position::GREEN_DOT_TRAINING, title: "Green Dot Training", active: true)
    @gd_trainer = Position.create!(id: Position::GREEN_DOT_TRAINER, title: "Green Dot Trainer", active: true)
    @other_trainer = Position.create!(title: "HQ Trainer", active: true)
    @gd_mentee = Position.create!(title: "Green Dot Mentee", active: true)
    @gd_mentor = Position.create!(title: "Green Dot Mentor", active: true)
    @general_mentor = Position.create!(id: Position::MENTOR, title: "Mentor", active: true)

    sign_in_as(@editor)
  end

  teardown do
    Current.reset
    travel_back
  end

  test "denies access without the edit slots role" do
    sign_in_as(@outsider)

    get scheduling_new_slot_pair_path

    assert_redirected_to me_root_path
    assert_equal "Admin or Edit Slots role required to manage slots.", flash[:error]
  end

  test "new renders both position lists without Position::MENTOR" do
    get scheduling_new_slot_pair_path(year: 2026)

    assert_response :success
    assert_select "h1", text: "Add Trainer/Training or Mentor/Mentee Pairs for 2026"
    assert_select "form[data-controller~=frame-refresh][data-frame-refresh-url-value=?]",
                  scheduling_slot_pair_partner_options_path(year: 2026)
    assert_select "select#slot_pair_slot_position_id[name='slot_pair[slot][position_id]'] option[value=?]",
                  @gd_training.id.to_s
    assert_select "select#slot_pair_slot_position_id option[value=?]", @gd_mentee.id.to_s
    assert_select "turbo-frame#slot-pair-partner select#slot_pair_partner_position_id" \
                  "[name='slot_pair[partner][position_id]'] option[value=?]", @gd_trainer.id.to_s
    assert_select "select#slot_pair_partner_position_id option[value=?]", @gd_mentor.id.to_s
    assert_select "select#slot_pair_partner_position_id option[value=?]", Position::MENTOR.to_s, count: 0
    assert_select "main", { text: /Not the Current Year/, count: 0 }
  end

  test "new for a prior year shows the plural warning callout" do
    get scheduling_new_slot_pair_path(year: 2025)

    assert_response :success
    assert_select "main", text: /Not the Current Year/
    assert_select "main", text: /creating slots while viewing a prior year/
  end

  test "new for next year has no prior year warning" do
    get scheduling_new_slot_pair_path(year: 2027)

    assert_response :success
    assert_select "h1", text: "Add Trainer/Training or Mentor/Mentee Pairs for 2027"
    assert_select "main", { text: /Not the Current Year/, count: 0 }
  end

  test "create makes two slots and redirects with both titles in the flash" do
    assert_difference "Slot.count", 2 do
      post scheduling_slot_pairs_path(year: 2026), params: {
        slot_pair: {
          slot: {
            position_id: @gd_mentee.id,
            description: "Sunday Swing",
            timezone: "America/Los_Angeles",
            venue: Slot::VENUE_EVENT_SEASON,
            begins: "2026-08-29 18:00",
            ends: "2026-08-30 00:15",
            url: "Meet at Green Dot tent.",
            max: 2,
            active: "1"
          },
          partner: {
            position_id: @gd_mentor.id,
            begins: "",
            ends: "",
            url: "Meet your mentees.",
            max: 3,
            active: "1"
          }
        }
      }
    end

    mentee_slot = Slot.find_by!(position_id: @gd_mentee.id)
    mentor_slot = Slot.find_by!(position_id: @gd_mentor.id)
    assert_equal mentor_slot.id, mentee_slot.trainer_slot_id
    assert_equal "Sunday Swing", mentor_slot.description
    assert_equal mentee_slot.begins, mentor_slot.begins
    assert_equal mentee_slot.ends, mentor_slot.ends
    assert_redirected_to scheduling_slots_position_path(@gd_mentee.id, year: 2026,
                                                        slot_id: mentee_slot.id)
    assert_equal "Green Dot Mentee and Green Dot Mentor slots created.", flash[:success]
  end

  test "create refuses negative max, oversized max, and unknown timezone with 422" do
    base_slot = {
      position_id: @gd_training.id,
      description: "Reno Session",
      timezone: "America/Los_Angeles",
      venue: Slot::VENUE_EVENT_SEASON,
      begins: "2026-08-29 09:00",
      ends: "2026-08-29 12:00",
      max: 20,
      active: "1"
    }
    base_partner = {
      position_id: @gd_trainer.id,
      begins: "",
      ends: "",
      max: 4,
      active: "1"
    }

    [
      [{ max: -1 }, {}, /Max sign-ups must be greater than or equal to 0\./],
      [{}, { max: "99999999999999999999" }, /Max sign-ups must be less than or equal to 10000\./],
      [{ timezone: "Mars/Olympus" }, {}, /Pick a timezone from the list\./]
    ].each do |slot_override, partner_override, pattern|
      assert_no_difference "Slot.count" do
        post scheduling_slot_pairs_path(year: 2026), params: {
          slot_pair: { slot: base_slot.merge(slot_override), partner: base_partner.merge(partner_override) }
        }
      end

      assert_response :unprocessable_entity
      assert_select "body", text: pattern
    end
  end

  test "create failure returns 422, keeps typed values and picked partner, and leaves blank partner times blank" do
    assert_no_difference "Slot.count" do
      post scheduling_slot_pairs_path(year: 2026), params: {
        slot_pair: {
          slot: {
            position_id: @gd_training.id,
            description: "Reno Session",
            timezone: "America/Los_Angeles",
            venue: Slot::VENUE_NON_EVENT,
            begins: "2026-08-29 12:00",
            ends: "2026-08-29 09:00",
            max: 20,
            active: "1"
          },
          partner: {
            position_id: @other_trainer.id,
            begins: "",
            ends: "",
            max: 4,
            active: "0"
          }
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select "input[name='slot_pair[slot][description]'][value='Reno Session']"
    # Keeps what the user picked (@other_trainer), not default_partner (@gd_trainer).
    assert_select "select#slot_pair_partner_position_id option[selected][value=?]", @other_trainer.id.to_s
    assert_select "input#slot_pair_partner_begins[value]", count: 0
    assert_select "input#slot_pair_partner_ends[value]", count: 0
  end

  test "partner_options preselects the default partner and survives an unknown or missing id" do
    get scheduling_slot_pair_partner_options_path(position_id: @gd_mentee.id, year: 2026)

    assert_response :success
    assert_select "turbo-frame#slot-pair-partner select#slot_pair_partner_position_id" \
                  "[name='slot_pair[partner][position_id]'] option[selected][value=?]",
                  @gd_mentor.id.to_s
    assert_select "select#slot_pair_partner_position_id option[value=?]", @gd_trainer.id.to_s, count: 0

    get scheduling_slot_pair_partner_options_path(position_id: 999_999, year: 2026)

    assert_response :success
    assert_select "turbo-frame#slot-pair-partner select#slot_pair_partner_position_id option[value=?]",
                  @gd_mentor.id.to_s
    assert_select "select#slot_pair_partner_position_id option[selected]", count: 0

    get scheduling_slot_pair_partner_options_path(year: 2026)

    assert_response :success
    assert_select "select#slot_pair_partner_position_id option[selected]", count: 0
  end

  test "create with a mismatched partner renders 422 with a blank unselected partner prompt" do
    assert_no_difference "Slot.count" do
      post scheduling_slot_pairs_path(year: 2026), params: {
        slot_pair: {
          slot: {
            position_id: @gd_training.id,
            description: "Reno Session",
            timezone: "America/Los_Angeles",
            venue: Slot::VENUE_EVENT_SEASON,
            begins: "2026-08-29 09:00",
            ends: "2026-08-29 12:00",
            max: 20,
            active: "1"
          },
          partner: {
            position_id: @gd_mentor.id,
            begins: "",
            ends: "",
            max: 4,
            active: "1"
          }
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select "select#slot_pair_partner_position_id option[value='']", text: "Select a position"
    assert_select "select#slot_pair_partner_position_id option[selected]", count: 0
  end

  test "partner_options shows trainer help text for a Position::TRAINERS training and none for a mentee" do
    get scheduling_slot_pair_partner_options_path(position_id: @gd_training.id, year: 2026)

    assert_response :success
    assert_select "turbo-frame#slot-pair-partner",
                  text: /The training pages only show trainers signed up for Green Dot Trainer\./

    get scheduling_slot_pair_partner_options_path(position_id: @gd_mentee.id, year: 2026)

    assert_response :success
    assert_select "turbo-frame#slot-pair-partner",
                  { text: /The training pages only show trainers signed up for/, count: 0 }
  end
end
