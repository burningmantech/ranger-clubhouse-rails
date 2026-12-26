# frozen_string_literal: true

require "test_helper"

class Scheduling::SlotsControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TimesheetAdminTestHelper # ensure_role / grant_role
  include CacheTestHelper
  include ReportCardTestHelper
  include ActiveSupport::Testing::TimeHelpers

  setup do
    travel_to Time.zone.local(2026, 7, 1, 12, 0, 0)
    Rails.cache.clear
    Current.reset

    @editor = person(:active_ranger)
    @outsider = person(:echelon_ranger)

    ensure_role(Role::EDIT_SLOTS, "Edit Slots")
    ensure_role(Role::MENTOR_INTERFACE, "Mentor")
    grant_role(@editor, Role::EDIT_SLOTS)
    grant_role(@outsider, Role::MENTOR_INTERFACE)

    @position = positions(:training_lead)
    @other_position = positions(:ood_position)
    @parent_position = Position.create!(title: "Trainer Cadre", active: true)
    @child_position = Position.create!(title: "Trainee Crew", active: true,
                                       parent_position_id: @parent_position.id)

    sign_in_as(@editor)
  end

  teardown do
    Current.reset
    travel_back
    Rails.cache.clear
  end

  def create_slot(position: @position, begins: "2026-08-25 06:45", ends: "2026-08-25 12:00", **attrs)
    Slot.create!({ position_id: position.id, begins:, ends:, max: 10,
                   description: "Morning", active: false }.merge(attrs))
  end

  test "denies access without the edit slots role" do
    sign_in_as(@outsider)

    get scheduling_slots_path

    assert_redirected_to me_root_path
    assert_equal "Admin or Edit Slots role required to manage slots.", flash[:error]
  end

  test "index groups slots by position with counts and inactive badge" do
    create_slot(active: true)
    create_slot(begins: "2026-08-26 06:45", ends: "2026-08-26 12:00")
    create_slot(position: @other_position, active: true)

    get scheduling_slots_path

    assert_response :success
    assert_select "body", text: /#{Regexp.escape(@position.title)}/
    assert_select "body", text: /2 slots/
    assert_select "body", text: /1 inactive/
    assert_select "body", text: /#{Regexp.escape(@other_position.title)}/
    assert_select "body", text: /Showing 2 positions with 3 slots/
    assert_select "a[href=?]", scheduling_new_slot_pair_path(year: 2026),
                  text: "Add Trainer/Training or Mentor/Mentee Pairs"
    assert_match(/adds two slots at once/,
                 card_answer("What does “Add Trainer/Training or Mentor/Mentee Pairs” do?"))
    assert_match(/linked to its mentor slot/, card_answer("Are the two slots linked?"))
    # No EventDate record exists for the year.
    assert_select "body", text: /Pre-Event Slot Dates Are Not Set Up/
  end

  test "index shows the pre-event period when event dates exist" do
    create_slot
    EventDate.create!(event_start: "2026-08-30", event_end: "2026-09-07",
                      pre_event_start: "2026-08-15", post_event_end: "2026-09-12",
                      pre_event_slot_start: "2026-08-20 00:00", pre_event_slot_end: "2026-08-29 00:00")

    get scheduling_slots_path

    assert_response :success
    assert_select "body", text: /pre-event period is/
  end

  test "index shows an empty state for a year without slots" do
    get scheduling_slots_path(year: 2024)

    assert_response :success
    assert_select "body", text: /No slots were found for 2024/
    assert_match(/adds two slots at once/,
                 card_answer("What does “Add Trainer/Training or Mentor/Mentee Pairs” do?"))
  end

  test "position page lists slots with linked slot details" do
    trainer_slot = create_slot(position: @parent_position, description: "Trainer shift", active: true)
    create_slot(position: @child_position, description: "Trainee shift",
                trainer_slot_id: trainer_slot.id, url: "See https://example.com/brief")

    get scheduling_slots_position_path(@child_position.id)

    assert_response :success
    assert_select "body", text: /Trainee shift/
    assert_select "body", text: /Multiplier: ##{trainer_slot.id}/
    assert_select "body", text: /0 of 10/
    # The additional info is collapsed behind a disclosure on this page only.
    assert_select "details > summary", text: "Details"
  end

  test "position page shows parent and child links" do
    parent_slot = create_slot(position: @parent_position, description: "Parent shift")
    child_slot = create_slot(position: @child_position, description: "Child shift",
                             parent_signup_slot_id: parent_slot.id)

    get scheduling_slots_position_path(@child_position.id)
    assert_select "body", text: /Parent: ##{parent_slot.id}/

    get scheduling_slots_position_path(@parent_position.id)
    assert_select "body", text: /Child: ##{child_slot.id}/
  end

  # Each row reads as Position Records reads: the time is the record's name,
  # with the description and id beneath it, and the venue among its attributes.
  test "position page lays each slot out as a record with its venue" do
    slot = create_slot(venue: Slot::VENUE_MULTISITE)

    get scheduling_slots_position_path(@position.id)

    assert_select "#slot-#{slot.id} th[scope=row]", text: /Morning · ##{slot.id}/
    # The short label shows; its hint rides in the title.
    assert_select "#slot-#{slot.id} td span[title=?]", slot.venue_label, text: slot.venue_short_label
    assert_select "#slot-#{slot.id} a[href=?]", scheduling_edit_slot_path(slot, year: 2026), text: "Edit Slot"
  end

  test "unknown position redirects back to the index" do
    get scheduling_slots_position_path(999_999)

    assert_redirected_to scheduling_slots_path(year: 2026)
    assert_equal "The position could not be found.", flash[:error]
  end

  test "creates a slot" do
    assert_difference "Slot.count", 1 do
      post scheduling_slots_path, params: {
        slot: { position_id: @position.id, description: "Sunset", begins: "2026-08-27 18:00",
                ends: "2026-08-28 00:00", timezone: "America/Los_Angeles", max: 5, active: "1" }
      }
    end

    slot = Slot.order(:id).last
    assert_equal 2026, slot.begins_year
    assert slot.active
    assert_redirected_to scheduling_slots_position_path(@position.id, year: 2026, slot_id: slot.id)
    assert_equal "Slot created.", flash[:success]
  end

  test "creates a slot with a venue, defaulting to event season" do
    post scheduling_slots_path, params: {
      slot: { position_id: @position.id, description: "Zoom", begins: "2026-08-27 18:00",
              ends: "2026-08-27 20:00", max: 5, venue: Slot::VENUE_VIRTUAL }
    }
    assert_equal Slot::VENUE_VIRTUAL, Slot.order(:id).last.venue

    get scheduling_new_slot_path

    assert_select "select[name='slot[venue]'] option[selected][value=?]", Slot::VENUE_EVENT_SEASON
  end

  test "new preselects multisite for a DPW/NVO position" do
    get scheduling_new_slot_path(position_id: Position::NVO_RANGER)

    assert_select "select[name='slot[venue]'] option[selected][value=?]", Slot::VENUE_MULTISITE

    get scheduling_new_slot_path(position_id: @position.id)

    assert_select "select[name='slot[venue]'] option[selected][value=?]", Slot::VENUE_EVENT_SEASON
  end

  test "create with an unknown venue re-renders the form" do
    assert_no_difference "Slot.count" do
      post scheduling_slots_path, params: {
        slot: { position_id: @position.id, description: "Somewhere", begins: "2026-08-27 18:00",
                ends: "2026-08-27 20:00", max: 5, venue: "moon" }
      }
    end

    assert_response :unprocessable_entity
    assert_select "body", text: /Pick a venue from the list/
  end

  test "create failure re-renders the form with errors" do
    assert_no_difference "Slot.count" do
      post scheduling_slots_path, params: {
        slot: { position_id: @position.id, description: "Backwards", begins: "2026-08-27 18:00",
                ends: "2026-08-27 06:00", max: 5 }
      }
    end

    assert_response :unprocessable_entity
    assert_select "body", text: /must be before the ending time|before/i
  end

  test "new for a prior year shows a warning callout" do
    get scheduling_new_slot_path(year: 2025)

    assert_response :success
    assert_select "main", text: /Not the Current Year/
  end

  test "new for the current year has no prior year warning" do
    get scheduling_new_slot_path

    assert_response :success
    assert_select "main", { text: /Not the Current Year/, count: 0 }
  end

  test "new for next year has no prior year warning" do
    get scheduling_new_slot_path(year: 2027)

    assert_response :success
    assert_select "h1", text: "Add Slot for 2027"
    assert_select "main", { text: /Not the Current Year/, count: 0 }
  end

  test "index reaches next year, offers it in the selector, and falls back for a later year" do
    create_slot(position: @position, begins: "2026-08-25 06:45", ends: "2026-08-25 12:00")
    create_slot(position: @other_position, begins: "2027-08-25 06:45", ends: "2027-08-25 12:00")

    get scheduling_slots_path(year: 2027)

    assert_response :success
    assert_select "h1", text: "2027 Slots"
    assert_select "select[name=year] option[value='2027']"
    assert_select "main", text: /#{Regexp.escape(@other_position.title)}/
    assert_select "main", text: /#{Regexp.escape(@position.title)}/, count: 0

    get scheduling_slots_path(year: 2028)

    assert_response :success
    assert_select "h1", text: "2026 Slots"
    assert_select "main", text: /#{Regexp.escape(@position.title)}/
    assert_select "main", text: /#{Regexp.escape(@other_position.title)}/, count: 0
  end

  test "create refuses negative max, oversized max, and unknown timezone with 422" do
    base = { position_id: @position.id, description: "Sunset", begins: "2026-08-27 18:00",
             ends: "2026-08-27 20:00", timezone: "America/Los_Angeles", max: 5 }

    [
      [{ max: -1 }, /Max sign-ups must be greater than or equal to 0\./],
      [{ max: "99999999999999999999" }, /Max sign-ups must be less than or equal to 10000\./],
      [{ timezone: "Mars/Olympus" }, /Pick a timezone from the list\./]
    ].each do |override, pattern|
      assert_no_difference "Slot.count" do
        post scheduling_slots_path, params: { slot: base.merge(override) }
      end

      assert_response :unprocessable_entity
      assert_select "body", text: pattern
    end
  end

  test "updates a slot" do
    slot = create_slot

    patch scheduling_slot_path(slot), params: { slot: { description: "Renamed" } }

    assert_redirected_to scheduling_slots_position_path(@position.id, year: 2026, slot_id: slot.id)
    assert_equal "Renamed", slot.reload.description
  end

  test "clearing a multiplier link survives a validation error and clears on retry" do
    mentor_slot = create_slot(position: @other_position, description: "Mentor shift")
    slot = create_slot(position: @position, trainer_slot_id: mentor_slot.id)

    patch scheduling_slot_path(slot, year: 2026), params: {
      slot: { trainer_slot_id: "", begins: "2026-08-25 12:00", ends: "2026-08-25 06:00" }
    }

    assert_response :unprocessable_entity
    assert_select "select[name='slot[trainer_slot_id]'] option[value='']", text: "(no multiplier slot)"
    assert_select "select[name='slot[trainer_slot_id]'] option[value=?]", mentor_slot.id.to_s
    assert_select "select[name='slot[trainer_slot_id]'] option[selected]", count: 0

    patch scheduling_slot_path(slot, year: 2026), params: {
      slot: { trainer_slot_id: "", begins: "2026-08-25 06:45", ends: "2026-08-25 12:00" }
    }

    assert_redirected_to scheduling_slots_position_path(@position.id, year: 2026, slot_id: slot.id)
    assert_nil slot.reload.trainer_slot_id
  end

  test "clearing a parent link survives a validation error and clears on retry" do
    parent_slot = create_slot(position: @other_position, description: "Parent shift")
    slot = create_slot(position: @position, parent_signup_slot_id: parent_slot.id)

    patch scheduling_slot_path(slot, year: 2026), params: {
      slot: { parent_signup_slot_id: "", begins: "2026-08-25 12:00", ends: "2026-08-25 06:00" }
    }

    assert_response :unprocessable_entity
    assert_select "select[name='slot[parent_signup_slot_id]'] option[value='']", text: "(no parent slot)"
    assert_select "select[name='slot[parent_signup_slot_id]'] option[value=?]", parent_slot.id.to_s
    assert_select "select[name='slot[parent_signup_slot_id]'] option[selected]", count: 0

    patch scheduling_slot_path(slot, year: 2026), params: {
      slot: { parent_signup_slot_id: "", begins: "2026-08-25 06:45", ends: "2026-08-25 12:00" }
    }

    assert_redirected_to scheduling_slots_position_path(@position.id, year: 2026, slot_id: slot.id)
    assert_nil slot.reload.parent_signup_slot_id
  end

  test "save as new clones the form values without links and keeps the original" do
    trainer_slot = create_slot(position: @parent_position, description: "Trainer shift")
    slot = create_slot(position: @child_position, description: "Original",
                       trainer_slot_id: trainer_slot.id)

    assert_difference "Slot.count", 1 do
      patch scheduling_slot_path(slot), params: {
        save_as_new: "1",
        slot: { position_id: @child_position.id, description: "Cloned", begins: "2026-08-25 06:45",
                ends: "2026-08-25 12:00", timezone: "America/Los_Angeles", max: 10,
                venue: Slot::VENUE_NON_EVENT, trainer_slot_id: trainer_slot.id }
      }
    end

    clone = Slot.order(:id).last
    assert_equal "Cloned", clone.description
    assert_equal Slot::VENUE_NON_EVENT, clone.venue
    assert_nil clone.trainer_slot_id
    assert_equal "Original", slot.reload.description
    assert_redirected_to scheduling_edit_slot_path(clone, year: 2026)
  end

  test "destroys a slot" do
    slot = create_slot

    assert_difference "Slot.count", -1 do
      delete scheduling_slot_path(slot)
    end

    assert_redirected_to scheduling_slots_position_path(@position.id, year: 2026)
  end

  test "position page filters by day, status, and description" do
    morning = create_slot(description: "Morning", active: true)
    sunset = create_slot(begins: "2026-08-26 06:45", ends: "2026-08-26 12:00", description: "Sunset")

    get scheduling_slots_position_path(@position.id, day: "2026-08-25")
    assert_response :success
    assert_select "input[name='slot_ids[]']", count: 1
    assert_select "tr#slot-#{morning.id}"
    assert_select "tr#slot-#{sunset.id}", count: 0
    assert_select "body", text: /Showing 1 of 2 slots/

    get scheduling_slots_position_path(@position.id, active: "inactive")
    assert_select "tr#slot-#{sunset.id}"
    assert_select "tr#slot-#{morning.id}", count: 0

    get scheduling_slots_position_path(@position.id, description: "Sunset")
    assert_select "tr#slot-#{sunset.id}"
    assert_select "tr#slot-#{morning.id}", count: 0
    # The dropdown lists every description for the position, filtered or not.
    assert_select "select[name='description'] option", text: "Morning"
  end

  test "position page renders scroll-to-element only for a slot shown on the page" do
    shown = create_slot(description: "Morning")
    filtered_out = create_slot(description: "Sunset")
    other_pos = create_slot(position: @other_position)

    get scheduling_slots_position_path(@position.id, year: 2026, description: "Morning", slot_id: shown.id)
    assert_response :success
    assert_select "[data-controller='scroll-to-element'][data-scroll-to-element-id-value='slot-#{shown.id}']"
    assert_select "input[name=slot_id]", count: 0
    assert_select "a[href*='slot_id']", count: 0

    get scheduling_slots_position_path(@position.id, year: 2026, description: "Morning", slot_id: filtered_out.id)
    assert_response :success
    assert_select "[data-controller='scroll-to-element']", count: 0

    get scheduling_slots_position_path(@position.id, year: 2026, slot_id: other_pos.id)
    assert_response :success
    assert_select "[data-controller='scroll-to-element']", count: 0

    get "#{scheduling_slots_position_path(@position.id, year: 2026)}&slot_id[]=#{shown.id}"
    assert_response :success
    assert_select "[data-controller='scroll-to-element']", count: 0
  end

  test "position page shows an empty state when no slots match the filters" do
    create_slot(description: "Morning")

    get scheduling_slots_position_path(@position.id, description: "zzz")

    assert_response :success
    assert_select "body", text: /No slots match the current filters/
  end

  test "bulk delete removes only the selected slots in the position and year" do
    keep = create_slot(description: "Keep")
    first = create_slot(begins: "2026-08-26 06:45", ends: "2026-08-26 12:00")
    second = create_slot(begins: "2026-08-27 06:45", ends: "2026-08-27 12:00")
    other_position_slot = create_slot(position: @other_position)
    prior_year_slot = create_slot(begins: "2025-08-26 06:45", ends: "2025-08-26 12:00")

    assert_difference "Slot.count", -2 do
      delete scheduling_slots_position_bulk_delete_path(@position.id, year: 2026),
             params: { slot_ids: [first.id, second.id, other_position_slot.id, prior_year_slot.id] }
    end

    assert_redirected_to scheduling_slots_position_path(@position.id, year: 2026)
    assert_equal "2 slots deleted.", flash[:success]
    assert Slot.exists?(keep.id)
    assert Slot.exists?(other_position_slot.id)
    assert Slot.exists?(prior_year_slot.id)
  end

  test "bulk delete cascades sign-ups" do
    slot = create_slot
    PersonSlot.create!(person: @editor, slot: slot)

    delete scheduling_slots_position_bulk_delete_path(@position.id, year: 2026),
           params: { slot_ids: [slot.id] }

    assert_equal "1 slot deleted.", flash[:success]
    assert_not Slot.exists?(slot.id)
    assert_not PersonSlot.exists?(slot_id: slot.id)
  end

  test "bulk delete with nothing selected redirects with an error" do
    create_slot

    assert_no_difference "Slot.count" do
      delete scheduling_slots_position_bulk_delete_path(@position.id, year: 2026)
    end

    assert_redirected_to scheduling_slots_position_path(@position.id, year: 2026)
    assert_equal "Select at least one slot to delete.", flash[:error]
  end

  # ActiveRecord reads "#{id}x" as the id, which deleted that slot.
  test "bulk delete with slot ids that are not ids deletes nothing" do
    slot = create_slot

    assert_no_difference "Slot.count" do
      delete scheduling_slots_position_bulk_delete_path(@position.id, year: 2026),
             params: { slot_ids: ["", "abc", "#{slot.id}x"] }
    end

    assert_equal "Select at least one slot to delete.", flash[:error]
  end

  test "repeat duplicates a slot without links" do
    trainer_slot = create_slot(position: @parent_position)
    slot = create_slot(position: @child_position, trainer_slot_id: trainer_slot.id, venue: Slot::VENUE_VIRTUAL)

    assert_difference "Slot.count", 1 do
      post scheduling_repeat_slot_path(slot)
    end

    copy = Slot.order(:id).last
    assert_equal slot.begins, copy.begins
    assert_equal slot.description, copy.description
    assert_equal Slot::VENUE_VIRTUAL, copy.venue
    assert_nil copy.trainer_slot_id
    assert_redirected_to scheduling_slots_position_path(@child_position.id, year: 2026, slot_id: copy.id)
    assert_equal "The slot has been repeated.", flash[:success]
  end

  test "repeat with add24 shifts the times by a day" do
    slot = create_slot

    post scheduling_repeat_slot_path(slot, add24: 1)

    copy = Slot.order(:id).last
    assert_equal slot.begins + 24.hours, copy.begins
    assert_equal slot.ends + 24.hours, copy.ends
    assert_redirected_to scheduling_slots_position_path(@position.id, year: 2026, slot_id: copy.id)
    assert_equal "The slot has been repeated with a 24 hour addition.", flash[:success]
  end

  test "set active all only touches the position and year" do
    first = create_slot
    second = create_slot(begins: "2026-08-26 06:45", ends: "2026-08-26 12:00")
    other_position_slot = create_slot(position: @other_position)
    prior_year_slot = create_slot(begins: "2025-08-26 06:45", ends: "2025-08-26 12:00")

    post scheduling_slots_position_active_path(@position.id, active: 1, year: 2026)

    assert_redirected_to scheduling_slots_position_path(@position.id, year: 2026)
    assert_equal "2 slots activated.", flash[:success]
    assert first.reload.active
    assert second.reload.active
    assert_not other_position_slot.reload.active
    assert_not prior_year_slot.reload.active

    post scheduling_slots_position_active_path(@position.id, active: 0, year: 2026)
    assert_equal "2 slots deactivated.", flash[:success]
    assert_not first.reload.active
  end

  # update_all skips Slot's callbacks, and an active trainer's slot is what
  # counts as teaching, so the action purges the trainers' role sets itself.
  test "set active all purges the role sets of the trainers on those slots" do
    position = positions(:non_eligible_position)
    slot = create_slot(position:, active: true)
    trainer = person(:echelon_ranger)
    TrainerStatus.create!(person_id: trainer.id, slot_id: slot.id, trainer_slot_id: slot.id,
                          status: TrainerStatus::STATUS_ATTENDED)

    with_cache_store do |cache|
      RoleManager.retrieve(trainer)
      key = RoleManager.cache_key(trainer.id)
      assert cache.exist?(key), "RoleManager did not cache the role set; test cannot prove invalidation"

      post scheduling_slots_position_active_path(position.id, active: 0, year: 2026)

      assert_equal "1 slot deactivated.", flash[:success]
      assert_not cache.exist?(key), "switching the slots off left a stale role set cached"
    end
  end

  test "link options renders choices for a child position" do
    trainer_slot = create_slot(position: @parent_position, description: "Trainer shift")

    get scheduling_slots_link_options_path(position_id: @child_position.id, year: 2026)

    assert_response :success
    assert_select "turbo-frame#slot-link-options"
    assert_select "option", text: /Trainer shift/
  end

  test "link options explains when the position is not a child position" do
    get scheduling_slots_link_options_path(position_id: @position.id, year: 2026)

    assert_response :success
    assert_select "body", text: /not a child position/
  end

  test "link options with a persisted slot id restores the stored link for its own position only" do
    mentor_slot = create_slot(position: @other_position, description: "Mentor shift")
    slot = create_slot(position: @position, trainer_slot_id: mentor_slot.id)

    get scheduling_edit_slot_path(slot, year: 2026)
    assert_select "form[data-frame-refresh-url-value=?]",
                  scheduling_slots_link_options_path(year: 2026, id: slot.id)

    get scheduling_slots_link_options_path(id: slot.id, position_id: @position.id, year: 2026)
    assert_response :success
    assert_select "select[name='slot[trainer_slot_id]'] option[selected][value=?]", mentor_slot.id.to_s

    get scheduling_slots_link_options_path(id: slot.id, position_id: @other_position.id,
                                           trainer_slot_id: mentor_slot.id, year: 2026)
    assert_response :success
    assert_select "select[name='slot[trainer_slot_id]'] option[value=?]", mentor_slot.id.to_s, count: 0
  end

  test "edit shows a linked slot selected even when it is outside the parent position" do
    mentor_slot = create_slot(position: @other_position, description: "Mentor shift")
    # @position has no parent_position_id, like RSCI Mentee linked to a Mentor slot.
    slot = create_slot(position: @position, trainer_slot_id: mentor_slot.id)

    get scheduling_edit_slot_path(slot, year: 2026)

    assert_response :success
    assert_select "select[name='slot[trainer_slot_id]'] option[selected][value=?]",
                  mentor_slot.id.to_s

    parent_slot = create_slot(position: @other_position, description: "Parent shift")
    linked_parent = create_slot(position: @position, parent_signup_slot_id: parent_slot.id)

    get scheduling_edit_slot_path(linked_parent, year: 2026)

    assert_response :success
    assert_select "select[name='slot[parent_signup_slot_id]'] option[selected][value=?]",
                  parent_slot.id.to_s
  end

  test "slot form wires the shared frame-refresh controller for link options" do
    get scheduling_new_slot_path(year: 2026)

    assert_response :success
    assert_select "form[data-controller~=frame-refresh][data-frame-refresh-url-value=?]",
                  scheduling_slots_link_options_path(year: 2026)
    assert_select "select[name='slot[position_id]'][data-action='change->frame-refresh#refresh']" \
                  "[data-frame-refresh-frame-param='slot-link-options']" \
                  "[data-frame-refresh-fields-param=?]",
                  %w[position_id trainer_slot_id parent_signup_slot_id].to_json
  end

  test "update, destroy, bulk_destroy, and set_active_all sync thru-signup authorizations with actor" do
    eligible_pos = positions(:ood_position)
    eligible_pos.update_columns(active: true, mvr_signup_eligible: true)
    other_pos = positions(:training_lead)
    other_pos.update_columns(active: true, mvr_signup_eligible: false)
    ranger = person(:echelon_ranger)

    # set_active_all activates -> creates row; deactivates -> removes row.
    slot = create_slot(position: eligible_pos, active: false)
    PersonSlot.create!(person: ranger, slot:)

    post scheduling_slots_position_active_path(eligible_pos.id, active: 1, year: 2026)
    row = PersonAuthorization.find_by(person_id: ranger.id, year: 2026,
                                      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
                                      authorized_thru: PersonAuthorization::THRU_SIGNUP, entity_id: slot.id)
    assert_not_nil row
    assert_equal @editor.id, row.authorized_by_id

    post scheduling_slots_position_active_path(eligible_pos.id, active: 0, year: 2026)
    assert_not PersonAuthorization.exists?(row.id)

    # update: activate, move year to 2027, then change position to non-eligible.
    patch scheduling_slot_path(slot), params: { slot: { active: "1" } }
    assert PersonAuthorization.exists?(person_id: ranger.id, year: 2026,
                                       authorized_thru: PersonAuthorization::THRU_SIGNUP, entity_id: slot.id)

    patch scheduling_slot_path(slot), params: {
      slot: { begins: "2027-08-25 06:45", ends: "2027-08-25 12:00" }
    }
    assert_not PersonAuthorization.exists?(person_id: ranger.id, year: 2026,
                                           authorized_thru: PersonAuthorization::THRU_SIGNUP, entity_id: slot.id)
    moved = PersonAuthorization.find_by(person_id: ranger.id, year: 2027,
                                        authorized_thru: PersonAuthorization::THRU_SIGNUP, entity_id: slot.id)
    assert_not_nil moved
    assert_equal @editor.id, moved.authorized_by_id

    patch scheduling_slot_path(slot), params: { slot: { position_id: other_pos.id } }
    assert_not PersonAuthorization.exists?(moved.id)

    # destroy removes thru-signup row.
    slot2 = create_slot(position: eligible_pos, active: true)
    PersonSlot.create!(person: ranger, slot: slot2)
    VehicleEligibility.sync_slots([slot2.id], authorized_by_id: @editor.id)
    assert PersonAuthorization.exists?(person_id: ranger.id, year: 2026,
                                       authorized_thru: PersonAuthorization::THRU_SIGNUP, entity_id: slot2.id)

    delete scheduling_slot_path(slot2, year: 2026)
    assert_not PersonAuthorization.exists?(person_id: ranger.id, year: 2026,
                                           authorized_thru: PersonAuthorization::THRU_SIGNUP, entity_id: slot2.id)

    # bulk_destroy removes thru-signup row.
    slot3 = create_slot(position: eligible_pos, active: true)
    PersonSlot.create!(person: ranger, slot: slot3)
    VehicleEligibility.sync_slots([slot3.id], authorized_by_id: @editor.id)
    assert PersonAuthorization.exists?(person_id: ranger.id, year: 2026,
                                       authorized_thru: PersonAuthorization::THRU_SIGNUP, entity_id: slot3.id)

    delete scheduling_slots_position_bulk_delete_path(eligible_pos.id, year: 2026),
           params: { slot_ids: [slot3.id] }
    assert_not PersonAuthorization.exists?(person_id: ranger.id, year: 2026,
                                           authorized_thru: PersonAuthorization::THRU_SIGNUP, entity_id: slot3.id)
  end
end
