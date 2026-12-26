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

  test "editing a linked slot and changing position away and back keeps the link on save" do
    mentee_pos = Position.create!(title: "RSCI Mentee", active: true)
    other_pos = Position.create!(title: "Other Duty", active: true)
    slot = Slot.create!(
      position: mentee_pos,
      begins: Time.zone.local(Current.year, 8, 25, 6, 45),
      ends: Time.zone.local(Current.year, 8, 25, 12, 0),
      max: 2,
      description: "Mentee Shift",
      active: true,
      trainer_slot_id: @trainer_slot.id
    )

    visit scheduling_edit_slot_path(slot, year: Current.year)
    wait_for_controller("frame-refresh", "form[data-controller~=frame-refresh]")

    assert_selector "turbo-frame#slot-link-options select[name='slot[trainer_slot_id]'] " \
                    "option[selected][value='#{@trainer_slot.id}']"

    select other_pos.title, from: "Position"
    assert_no_selector "turbo-frame#slot-link-options select[name='slot[trainer_slot_id]'] " \
                       "option[value='#{@trainer_slot.id}']", wait: 5

    select mentee_pos.title, from: "Position"
    assert_selector "turbo-frame#slot-link-options select[name='slot[trainer_slot_id]'] " \
                    "option[selected][value='#{@trainer_slot.id}']", wait: 5

    click_on "Save Slot"

    assert_text "Slot updated."
    assert_equal @trainer_slot.id, slot.reload.trainer_slot_id
  end

  test "adding a mentee slot pair preselects the mentor, keeps typed fields, and links both slots" do
    mentee = Position.create!(title: "Green Dot Mentee", active: true)
    mentor = Position.create!(title: "Green Dot Mentor", active: true)

    visit scheduling_new_slot_pair_path(year: Current.year)

    fill_in "Description", with: "Sunday Swing"
    select mentee.title, from: "slot_pair_slot_position_id"

    assert_selector "turbo-frame#slot-pair-partner select#slot_pair_partner_position_id option[selected]",
                    text: mentor.title, wait: 5
    assert_equal "Sunday Swing", find_field("Description").value

    find("#slot_pair_slot_begins").set("#{Current.year}-08-29 18:00")
    find("[data-vc-close]").click
    find("#slot_pair_slot_ends").set("#{Current.year}-08-30 00:15")
    find("[data-vc-close]").click
    fill_in "slot_pair_slot_max", with: "2"
    fill_in "slot_pair_partner_max", with: "3"

    click_on "Save Slot Pair"

    assert_text "Green Dot Mentee and Green Dot Mentor slots created."

    mentee_slot = Slot.find_by!(position_id: mentee.id)
    mentor_slot = Slot.find_by!(position_id: mentor.id)
    assert_equal "Sunday Swing", mentee_slot.description
    assert_equal "Sunday Swing", mentor_slot.description
    assert_equal mentee_slot.begins, mentor_slot.begins
    assert_equal mentee_slot.ends, mentor_slot.ends
    assert_equal mentor_slot.id, mentee_slot.trainer_slot_id
  end

  test "changing the left position clears the old partner and invalidates the form until the new default loads" do
    mentee = Position.create!(title: "Green Dot Mentee", active: true)
    mentor = Position.create!(title: "Green Dot Mentor", active: true)
    training = Position.create!(id: Position::GREEN_DOT_TRAINING, title: "Green Dot Training", active: true)
    trainer = Position.create!(id: Position::GREEN_DOT_TRAINER, title: "Green Dot Trainer", active: true)

    visit scheduling_new_slot_pair_path(year: Current.year)
    wait_for_controller("frame-refresh", "form[data-controller~=frame-refresh]")

    fill_in "Description", with: "Morning Session"
    find("#slot_pair_slot_begins").set("#{Current.year}-08-29 09:00")
    find("[data-vc-close]").click
    find("#slot_pair_slot_ends").set("#{Current.year}-08-29 12:00")
    find("[data-vc-close]").click
    fill_in "slot_pair_slot_max", with: "20"
    fill_in "slot_pair_partner_max", with: "4"

    select mentee.title, from: "slot_pair_slot_position_id"
    assert_selector "turbo-frame#slot-pair-partner select#slot_pair_partner_position_id option[selected]",
                    text: mentor.title, wait: 5

    assert page.evaluate_script("document.querySelector('form[data-controller~=frame-refresh]').checkValidity()")

    during_load = page.evaluate_script(<<~JS)
      (() => {
        const form = document.querySelector("form[data-controller~=frame-refresh]")
        const left = form.querySelector("#slot_pair_slot_position_id")
        const partner = form.querySelector("#slot_pair_partner_position_id")
        left.value = #{training.id.to_s.to_json}
        left.dispatchEvent(new Event("change", { bubbles: true }))
        return { partnerValue: partner.value, valid: form.checkValidity() }
      })()
    JS

    assert_equal "", during_load["partnerValue"]
    assert_not during_load["valid"]

    assert_selector "turbo-frame#slot-pair-partner select#slot_pair_partner_position_id option[selected]",
                    text: trainer.title, wait: 5
  end

  test "picking a valid partner while the partner frame loads keeps that pick after the frame renders" do
    training = Position.create!(id: Position::GREEN_DOT_TRAINING, title: "Green Dot Training", active: true)
    Position.create!(id: Position::GREEN_DOT_TRAINER, title: "Green Dot Trainer", active: true)
    other_trainer = Position.create!(id: Position::HQ_TRAINER, title: "HQ Trainer", active: true)

    visit scheduling_new_slot_pair_path(year: Current.year)
    wait_for_controller("frame-refresh", "form[data-controller~=frame-refresh]")

    page.execute_script(<<~JS)
      const form = document.querySelector("form[data-controller~=frame-refresh]")
      const left = form.querySelector("#slot_pair_slot_position_id")
      const partner = form.querySelector("#slot_pair_partner_position_id")
      left.value = #{training.id.to_s.to_json}
      left.dispatchEvent(new Event("change", { bubbles: true }))
      partner.value = #{other_trainer.id.to_s.to_json}
    JS

    assert_selector "turbo-frame#slot-pair-partner",
                    text: "The training pages only show trainers signed up for Green Dot Trainer.", wait: 5
    assert_equal other_trainer.id.to_s, find("#slot_pair_partner_position_id").value
  end
end
