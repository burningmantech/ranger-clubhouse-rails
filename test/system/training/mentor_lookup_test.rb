# frozen_string_literal: true

require "application_system_test_case"

# Mentor Assignment's Find by Callsign (callsign_lookup_controller): a mentor
# slot takes someone who does not hold the mentor position, through the slot's
# own select, and text typed but never taken is not dropped by a save.
class Training::MentorLookupTest < ApplicationSystemTestCase
  include TimesheetAdminTestHelper # ensure_role / grant_role
  include ArtMentoringTestHelper
  include PersonTestFactory

  setup do
    setup_art_mentoring
    ensure_role(Role::ART_TRAINER_BASE | Position::GREEN_DOT_TRAINING, "Green Dot Interface")
    trainer = person(:retired_ranger)
    grant_role(trainer, Role::ART_TRAINER_BASE | Position::GREEN_DOT_TRAINING)

    # No clock is moved under a browser: a shift two days back, in its own year.
    begins = 2.days.ago.change(min: 0)
    @slot = mentee_shift(begins)
    @tinsel = mentee_entry(create_person("Tinsel"), begins, off_duty: begins + 6.hours, slot: @slot)
    @wanderer = create_person("Wanderer", status: Person::INACTIVE)
    @select = "walks_#{@tinsel.id}_mentors_0_id"
    @lookup = "walk-#{@tinsel.id}-mentor-0-lookup-input"

    sign_in(trainer)
    visit training_mentoring_assignment_shift_path("green-dot", @slot.id, year: begins.year)
  end

  def open_lookup = find("button[aria-label='Find by Callsign: mentor 1 for Tinsel']").click

  test "a person found by callsign joins the slot's select and is saved as the mentor" do
    open_lookup
    assert_equal @lookup, evaluate_script("document.activeElement.id")

    fill_in @lookup, with: "wan"
    assert_selector "[role=option]", text: "Wanderer", wait: 5
    assert_selector "[role=option]", text: "inactive"
    find_by_id(@lookup).send_keys(:arrow_down, :enter)

    assert_no_selector "##{@lookup}", visible: true
    assert_current_path(/assignment\/#{@slot.id}/, ignore_query: true)
    assert_equal "Wanderer", find_by_id(@select).find("optgroup[label='Not a current mentor'] option:checked").text
    assert_equal @select, evaluate_script("document.activeElement.id")

    click_button "Save This Shift"
    assert_text "Recorded 1 mentee."
    assert PersonMentor.exists?(timesheet_id: @tinsel.id, mentor_id: @wanderer.id)
  end

  test "a callsign typed but not taken stops the save, and Escape closes the lookup" do
    open_lookup
    fill_in @lookup, with: "wan"
    assert_selector "[role=option]", text: "Wanderer", wait: 5
    assert_no_selector "[role=option]", text: "Tinsel"

    click_button "Save This Shift"
    assert_equal "Pick a callsign from the list, or clear this box.",
                 evaluate_script("document.getElementById('#{@lookup}').validationMessage")
    assert_not PersonMentor.exists?(timesheet_id: @tinsel.id)

    # The first Escape closes the list, the second the lookup.
    find_by_id(@lookup).send_keys(:escape, :escape)
    assert_no_selector "##{@lookup}", visible: true
    assert_selector "button[aria-expanded=false]", text: "Find by Callsign", count: ArtMentoring::Assignment::MENTOR_SLOTS
    assert_equal "", evaluate_script("document.getElementById('#{@lookup}').validationMessage")
  end
end
