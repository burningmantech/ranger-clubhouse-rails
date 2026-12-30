# frozen_string_literal: true

require "application_system_test_case"

# Proves Task Rail in-place morphing on /hq/:id/shift-manage:
# 1. Start, inline split, and end (via too-short modal) morph in place without
#    moving scrollTop or growing history.
# 2. Full check-in (two messages -> review -> imminent shift -> radio step) and
#    check-out (end after 6 hours -> confirm -> radio step) keep scrollTop
#    unchanged and keep the selected rail line highlighted after Turbo's load event.
# 3. The stage is as tall as its content, up to 34rem beside the task list, so a long
#    message that arrives in place leaves the main button on a tablet's screen.
class Hq::ShiftManageTest < ApplicationSystemTestCase
  include TimesheetAdminTestHelper # ensure_role / grant_role

  HQ_SHIFT = "[data-controller~=hq-shift]"

  setup do
    travel_to Time.zone.local(Current.year, 7, 1, 12, 0, 0)
    @operator = person(:ranger_with_custom_gender)
    @ranger = person(:active_ranger)
    ensure_role(Role::SHIFT_MANAGEMENT, "Shift Management")
    grant_role(@operator, Role::SHIFT_MANAGEMENT)

    # The HQ shell's training lookup falls back to this position.
    Position.find_or_create_by!(id: Position::TRAINING) do |position|
      position.title = "In-Person Training"
      position.type = Position::TYPE_TRAINING
      position.active = true
    end

    @ranger.update_columns(on_site: true)
    @first_position = Position.create!(title: "HQ Dirt", active: true, no_training_required: true)
    @second_position = Position.create!(title: "HQ Tech Ops", active: true, no_training_required: true)
    PersonPosition.create!(person_id: @ranger.id, position_id: @first_position.id)
    PersonPosition.create!(person_id: @ranger.id, position_id: @second_position.id)
  end

  teardown do
    Current.reset
    travel_back
  end

  test "start, split, and end shift morph in place without moving scroll or growing history" do
    sign_in(@operator)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 1180, height: 820,
                                                                           deviceScaleFactor: 1, mobile: false)
    visit hq_shift_manage_path(@ranger, task: "shift")
    close_dialog
    wait_for_controller "hq-shift", HQ_SHIFT
    arm_morph_tracking

    # --- Start Shift ---
    select @first_position.title, from: "Position"
    scroll_to_center("#hq-stage input[type='submit'][value='Start Shift']")
    before_scroll = drawer_scroll_top
    before_history = history_length
    assert_operator before_scroll, :>, 0

    within("#hq-stage") { click_button "Start Shift" }

    assert_selector "nav a[data-task='shift']", text: /HQ Dirt started at/
    assert_selector "nav a[data-task='gear'][aria-current='true']"
    assert_in_place(before_scroll, before_history, "after Start Shift")

    # --- Open Shift task & Split Shift inline ---
    find("nav a[data-task='shift']").click
    assert_selector "#hq-stage", text: /Are you finished with your HQ Dirt shift\?/
    assert_selector "nav a[data-task='shift'][aria-current='true']"

    within("#hq-stage") { click_link "Split Shift" }
    assert_selector "#hq-stage", text: /Which position are you going to\?/
    select @second_position.title, from: "Position"
    scroll_to_center("#hq-stage input[type='submit'][value='Split Shift']")
    before_scroll = drawer_scroll_top
    before_history = history_length
    assert_operator before_scroll, :>, 0

    within("#hq-stage") { click_button "Split Shift" }

    assert_selector "nav a[data-task='shift'][aria-current='true']", text: /Confirm HQ Dirt/
    assert_in_place(before_scroll, before_history, "after Split Shift")

    # Confirm the ended first half so Shift shows on_duty for the second half.
    within("#hq-stage") { click_link "Yes, Mark Correct" }
    assert_selector "nav a[data-task='gear'][aria-current='true']"

    find("nav a[data-task='shift']").click
    assert_selector "#hq-stage", text: /Are you finished with your HQ Tech Ops shift\?/

    # --- End Shift (via the too-short dialog) ---
    scroll_to_center("#hq-stage a[href*='/shift/end']")
    before_scroll = drawer_scroll_top
    before_history = history_length
    assert_operator before_scroll, :>, 0

    within("#hq-stage") { click_link "End Shift" }
    within("dialog#shift-too-short-modal[open]") do
      click_link "Duration Is Correct — End Shift"
    end

    assert_selector "nav a[data-task='shift'][aria-current='true']", text: /Confirm /
    assert_no_selector "dialog#shift-too-short-modal[open]"
    assert_in_place(before_scroll, before_history, "after End Shift")
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "check-in from two messages to radio and check-out after 6 hours keep the scroll in place" do
    PersonAgreement.create!(person_id: @ranger.id, year: Current.year,
                            agreement_tag: Document::RADIO_CHECKOUT_AGREEMENT_TAG)
    sender = person(:retired_ranger)
    PersonMessage.create!(message_type: PersonMessage::MESSAGE_TYPE_CONTACT, person_id: @ranger.id,
                          creator_person_id: sender.id, sender_person_id: sender.id,
                          sender_type: PersonMessage::SENDER_TYPE_PERSON,
                          subject: "Camp move", body: "Moved two blocks over.", created_at: 2.hours.ago)
    PersonMessage.create!(message_type: PersonMessage::MESSAGE_TYPE_CONTACT, person_id: @ranger.id,
                          creator_person_id: sender.id, sender_person_id: sender.id,
                          sender_type: PersonMessage::SENDER_TYPE_PERSON,
                          subject: "Lost radio", body: "Turned up at Berlin.", created_at: 1.hour.ago)
    past = Timesheet.new(person_id: @ranger.id, position_id: @first_position.id,
                         on_duty: 2.days.ago, off_duty: 2.days.ago + 6.hours,
                         review_status: Timesheet::STATUS_UNVERIFIED)
    past.save!(validate: false)
    slot = Slot.create!(position_id: @first_position.id, begins: 30.minutes.from_now,
                        ends: 6.hours.from_now, description: "Swing",
                        timezone: Time.zone.name, max: 10, active: true)
    PersonSlot.create!(person_id: @ranger.id, slot_id: slot.id)

    sign_in(@operator)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 1440, height: 900,
                                                                           deviceScaleFactor: 1, mobile: false)
    visit hq_shift_manage_path(@ranger)
    close_dialog
    # A plain visit opens on the unreviewed entry; this check-in starts at the messages.
    assert_selected_line("review")
    visit hq_shift_manage_path(@ranger, from: "messages")
    wait_for_controller "hq-shift", HQ_SHIFT
    arm_morph_tracking

    scroll_to_center("#hq-stage .btn-primary")
    scroll = drawer_scroll_top
    assert_operator scroll, :>, 0

    # Message 1 -> Message 2
    assert_selected_line("messages")
    within("#hq-stage") { click_link "Mark As Delivered" }
    assert_selector "nav a[data-task='messages'][aria-current='true']", text: /1 to deliver/
    assert_selected_line("messages")
    assert_equal scroll, drawer_scroll_top

    # Message 2 -> Timesheet Review
    within("#hq-stage") { click_link "Mark As Delivered" }
    assert_selector "nav a[data-task='review'][aria-current='true']", text: /1 entry to review/
    assert_selected_line("review")
    assert_equal scroll, drawer_scroll_top

    # Timesheet Review -> Shift (imminent sign-up)
    assert_primary_inside_stage_and_single_row("review")
    within("#hq-stage") { click_link "Yes, Mark Correct" }
    assert_selector "nav a[data-task='shift'][aria-current='true']", text: /HQ Dirt starts at/
    assert_selected_line("shift")
    assert_equal scroll, drawer_scroll_top

    # Shift -> Radios & Gear
    within("#hq-stage") { click_link "Start Shift" }
    assert_selector "nav a[data-task='gear'][aria-current='true']", text: /Give 1 shift radio/
    assert_selected_line("gear")
    assert_equal scroll, drawer_scroll_top
    assert_equal true, page.evaluate_script("document.querySelector(#{HQ_SHIFT.to_json})?.kept")

    # Fast-forward: 6 hours on duty with a shift radio out, then end -> confirm -> radio step.
    on_duty = Timesheet.find_person_on_duty(@ranger.id)
    on_duty.update_columns(on_duty: 6.hours.ago)
    radio = Asset.create!(barcode: "1142", type: Asset::TYPE_RADIO, year: Current.year, shift_only: true)
    PersonAsset.create!(person_id: @ranger.id, asset_id: radio.id, checked_out: 6.hours.ago)

    visit hq_shift_manage_path(@ranger)
    wait_for_controller "hq-shift", HQ_SHIFT
    arm_morph_tracking

    scroll_to_center("#hq-stage .btn-primary")
    scroll = drawer_scroll_top
    assert_operator scroll, :>, 0
    assert_selected_line("shift")

    # End Dirt Shift -> Confirm hours & position
    within("#hq-stage") { click_link "End Shift" }
    assert_selector "#hq-stage", text: /Is that right\?/
    assert_selected_line("shift")
    assert_equal scroll, drawer_scroll_top

    # Confirm -> Radios & Gear (collect radio 1142)
    within("#hq-stage") { click_link "Yes, Mark Correct" }
    assert_selector "nav a[data-task='gear'][aria-current='true']", text: /Collect shift radio 1142/
    assert_selected_line("gear")
    assert_equal scroll, drawer_scroll_top
    assert_equal true, page.evaluate_script("document.querySelector(#{HQ_SHIFT.to_json})?.kept")
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  # Next Person opens the navbar's search, which needs Event Management as well.
  test "next person opens the search" do
    ensure_role(Role::EVENT_MANAGEMENT, "Event Management")
    grant_role(@operator, Role::EVENT_MANAGEMENT)
    @ranger.update_columns(on_site: false)

    sign_in(@operator)
    visit hq_shift_manage_path(@ranger)
    close_dialog if page.has_css?("dialog[open]", wait: 2)
    wait_for_controller "hq-shift", HQ_SHIFT
    within("#hq-stage") { click_button "Next Person" }

    assert_selector "dialog[open][aria-label='Search']"
  end

  test "long title layout at 1180x820, message scroll reset, and double-click guard" do
    # Pass In-Person Training so the eligibility alert does not toggle between off-duty and on-duty.
    training_slot = Slot.create!(position_id: Position::TRAINING, begins: 10.days.ago,
                                 ends: 10.days.ago + 4.hours, active: true)
    PersonSlot.create!(person_id: @ranger.id, slot_id: training_slot.id)
    TraineeStatus.create!(person_id: @ranger.id, slot_id: training_slot.id, status: TraineeStatus::STATUS_PASSED)

    long_title = "Vehicle Maintenance Lead - Pre-Event"
    longer_title = "Vehicle Maintenance Lead - Pre-Event Ops"
    long_pos = Position.create!(title: long_title, active: true, no_training_required: true)
    longer_pos = Position.create!(title: longer_title, active: true, no_training_required: true)
    PersonPosition.create!(person_id: @ranger.id, position_id: long_pos.id)
    PersonPosition.create!(person_id: @ranger.id, position_id: longer_pos.id)

    sender = person(:retired_ranger)
    long_body = (1..24).map { |i| "Paragraph #{i}: meet at HQ window before muster." }.join("\n\n")
    msg1 = PersonMessage.create!(message_type: PersonMessage::MESSAGE_TYPE_CONTACT, person_id: @ranger.id,
                                 creator_person_id: sender.id, sender_person_id: sender.id,
                                 sender_type: PersonMessage::SENDER_TYPE_PERSON,
                                 subject: "Long briefing", body: long_body, created_at: 3.hours.ago)
    msg2 = PersonMessage.create!(message_type: PersonMessage::MESSAGE_TYPE_CONTACT, person_id: @ranger.id,
                                 creator_person_id: sender.id, sender_person_id: sender.id,
                                 sender_type: PersonMessage::SENDER_TYPE_PERSON,
                                 subject: "Second message", body: long_body, created_at: 2.hours.ago)
    msg3 = PersonMessage.create!(message_type: PersonMessage::MESSAGE_TYPE_CONTACT, person_id: @ranger.id,
                                 creator_person_id: sender.id, sender_person_id: sender.id,
                                 sender_type: PersonMessage::SENDER_TYPE_PERSON,
                                 subject: "Third message", body: "Short note.", created_at: 1.hour.ago)
    slot = Slot.create!(position_id: long_pos.id, begins: 30.minutes.from_now,
                        ends: 6.hours.from_now, description: "Swing",
                        timezone: Time.zone.name, max: 10, active: true)
    PersonSlot.create!(person_id: @ranger.id, slot_id: slot.id)

    sign_in(@operator)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 1180, height: 820,
                                                                           deviceScaleFactor: 1, mobile: false)
    visit hq_shift_manage_path(@ranger)
    close_dialog
    wait_for_controller "hq-shift", HQ_SHIFT

    # 1. Message scroll reset: scroll msg1 to the bottom, deliver, msg2 opens at scrollTop 0,
    #    and the check-marked completion message is announced in #live-region.
    assert_selector "#hq-stage-body-messages-#{msg1.id}"
    scrolled_to = page.evaluate_script(<<~JS)
      (() => {
        const el = document.getElementById("hq-stage-body-messages-#{msg1.id}")
        el.scrollTop = el.scrollHeight
        return el.scrollTop
      })()
    JS
    assert_operator scrolled_to, :>, 0

    assert_primary_inside_stage_and_single_row("messages 1")
    assert_primary_on_screen("a message longer than the screen")

    within("#hq-stage") { click_link "Mark As Delivered" }
    assert_selector "#hq-stage-body-messages-#{msg2.id}"
    assert_equal 0, page.evaluate_script("document.getElementById('hq-stage-body-messages-#{msg2.id}').scrollTop")
    assert_selector "#live-region", text: "Message marked as delivered.", visible: :all

    # 2. Repeat-press hold: real double click delivers one message, and an iPad-style second
    #    single click (detail: 1) as soon as the next message appears is held and ignored.
    wait_until_not_held
    page.execute_script(<<~JS)
      document.addEventListener("turbo:load", () => {
        window.lateSubmits = 0
        document.addEventListener("turbo:submit-start", () => window.lateSubmits++)
        document.querySelector("#hq-stage .btn-primary")
                .dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true, detail: 1 }))
      }, { once: true })
    JS
    find("#hq-stage .btn-primary").double_click
    assert_selector "#hq-stage-body-messages-#{msg3.id}"
    assert_selector "nav a[data-task='messages']", text: /1 to deliver/
    assert_no_text "There is nothing to deliver"
    wait_until_not_held
    assert_equal 0, page.evaluate_script("window.lateSubmits"), "a quick second tap delivered the next message"
    assert msg2.reload.thread_delivered?(@ranger.id)
    assert_not msg3.reload.thread_delivered?(@ranger.id)

    # Deliver the last message -> Shift (imminent 36-char slot).
    within("#hq-stage") { click_link "Mark As Delivered" }
    assert_selector "#hq-stage", text: /Are you here for your #{Regexp.escape(long_title)} shift/
    assert_primary_inside_stage_and_single_row("start with 36-char title")

    # 3. Split from 40-char position into 36-char position -> confirm -> position_wrong -> on_duty -> ended.
    prev = Timesheet.new(person_id: @ranger.id, position_id: longer_pos.id,
                         on_duty: 6.hours.ago, off_duty: 10.minutes.ago,
                         review_status: Timesheet::STATUS_UNVERIFIED)
    prev.save!(validate: false)
    current = Timesheet.new(person_id: @ranger.id, position_id: long_pos.id,
                            on_duty: 10.minutes.ago, previous_timesheet_id: prev.id,
                            review_status: Timesheet::STATUS_UNVERIFIED)
    current.save!(validate: false)

    # Confirm after split with 40-char title: no scrollbar, single row.
    visit hq_shift_manage_path(@ranger, task: :shift)
    wait_for_controller "hq-shift", HQ_SHIFT
    assert_selector "#hq-stage", text: /on #{Regexp.escape(longer_title)}\. Is that right\?/
    assert_selector "#hq-stage a", text: "Go to Current Shift"
    assert_primary_inside_stage_and_single_row("confirm after split")
    assert_stage_body_no_scroll("confirm after split with 40-char title")

    # position_wrong with 40-char title: no scrollbar, single row.
    within("#hq-stage") { click_link "No, Fix Entry" }
    assert_selector "#hq-stage", text: /What needs to be corrected\?/
    assert_stage_body_no_scroll("corrections with 40-char title")
    within("#hq-stage") { click_link "Wrong Position" }
    assert_selector "#hq-stage", text: /Which position was this shift for\?/
    assert_primary_inside_stage_and_single_row("position_wrong")
    assert_stage_body_no_scroll("position_wrong with 40-char title")
    assert_select_fits_longest_option("#hq-stage select")
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 375, height: 812,
                                                                           deviceScaleFactor: 1, mobile: false)
    assert_stage_body_no_horizontal_scroll("position_wrong on a phone")
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 1180, height: 820,
                                                                           deviceScaleFactor: 1, mobile: false)

    # Confirm prev so Shift shows on_duty (36-char title) with resumable shift in the body.
    # Cancel goes back one step at a time: to the corrections, then to the question.
    within("#hq-stage") { click_link "Cancel" }
    assert_selector "#hq-stage", text: /What needs to be corrected\?/
    within("#hq-stage") { click_link "Cancel" }
    within("#hq-stage") { click_link "Yes, Mark Correct" }
    find("nav a[data-task='shift']").click
    assert_selector "#hq-stage", text: /Are you finished with your #{Regexp.escape(long_title)} shift\?/
    assert_selector "#hq-stage-body-shift", text: /Before this: #{Regexp.escape(longer_title)}, until/
    assert_primary_inside_stage_and_single_row("on_duty after split with 36-char title")

    # Ended (verified) at 1180x820: single row.
    current.update_columns(on_duty: 6.hours.ago, off_duty: 5.minutes.ago,
                           review_status: Timesheet::STATUS_VERIFIED)
    visit hq_shift_manage_path(@ranger, task: :shift)
    wait_for_controller "hq-shift", HQ_SHIFT
    assert_selector "#hq-stage", text: /Marked correct\./
    assert_selector "#hq-stage-body-shift a", text: "Start Another Shift"
    assert_primary_inside_stage_and_single_row("ended at 1180")

    # Suspended person at 1180x820: stage scrolls into view on connect so main button ends inside viewport.
    @ranger.update_columns(status: Person::SUSPENDED)
    visit hq_shift_manage_path(@ranger)
    wait_for_controller "hq-shift", HQ_SHIFT
    assert_selector "#hq-stage .btn-primary"
    assert_primary_on_screen("suspended person")
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "three barcode scans in a row without touching the mouse, plus expired dialog close" do
    PersonAgreement.create!(person_id: @ranger.id, year: Current.year,
                            agreement_tag: Document::RADIO_CHECKOUT_AGREEMENT_TAG)
    Provision.create!(person: @ranger, type: Provision::RADIO_SHIFT, status: Provision::AVAILABLE,
                      source_year: Current.year)
    Asset.create!(barcode: "1142", type: Asset::TYPE_RADIO, year: Current.year, shift_only: true)
    Asset.create!(barcode: "1143", type: Asset::TYPE_RADIO, year: Current.year, shift_only: true)
    expired = Asset.create!(barcode: "9999", type: Asset::TYPE_RADIO, year: Current.year, shift_only: true,
                            expires_at: 1.day.ago)
    on_duty = Timesheet.new(person_id: @ranger.id, position_id: @first_position.id,
                            on_duty: 5.minutes.ago, review_status: Timesheet::STATUS_UNVERIFIED)
    on_duty.save!(validate: false)

    sign_in(@operator)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 1180, height: 820,
                                                                           deviceScaleFactor: 1, mobile: false)
    # A plain visit just after a start opens on the radio, with the barcode field ready.
    visit hq_shift_manage_path(@ranger)
    close_dialog
    wait_for_controller "hq-shift", HQ_SHIFT
    arm_morph_tracking

    assert_selector "#hq-stage", text: /Hand #{Regexp.escape(@ranger.callsign)} 2 shift radios\. Scan it first\./
    scroll_to_center("#checkout-barcode")
    scroll = drawer_scroll_top
    assert_operator scroll, :>, 0
    assert_barcode_ready("initial load")

    # Scan 1: valid radio 1142 (keyboard only, no mouse click on field).
    page.driver.browser.action.send_keys("1142", :enter).perform
    assert_selector "#hq-stage", text: /Hand #{Regexp.escape(@ranger.callsign)} 1 more shift radio\. Scan it first\./
    assert_selector "#hq-stage", text: /Radio 1142/
    assert_equal scroll, drawer_scroll_top
    assert_barcode_ready("after scan 1")

    # Scan 2: unknown barcode (still empty, focused, no scroll).
    page.driver.browser.action.send_keys("NOSUCHBARCODE", :enter).perform
    assert_text 'Barcode "NOSUCHBARCODE" was not found.'
    assert_equal scroll, drawer_scroll_top
    assert_barcode_ready("after unknown scan")

    # Scan 3: second valid radio 1143 -> gear_out ("You are all set") with Scan More Gear focused.
    page.driver.browser.action.send_keys("1143", :enter).perform
    assert_selector "#hq-stage", text: /You are all set\. Bring your 2 shift radios back after your shift\./
    assert_selector "#hq-stage", text: /Radio 1143/
    assert_equal scroll, drawer_scroll_top
    assert_barcode_ready("after scan 3")

    # Scan 4: expired asset opens #asset-expired-modal; closing empties and refocuses #checkout-barcode.
    page.driver.browser.action.send_keys(expired.barcode, :enter).perform
    assert_selector "dialog#asset-expired-modal[open]"
    within("dialog#asset-expired-modal[open]") { click_button "Cancel" }
    assert_no_selector "dialog#asset-expired-modal[open]"
    assert_barcode_ready("after closing expired modal")
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "whole check-out from End Shift to Mark Off Site by pressing only the primary button at 1180x820" do
    training_slot = Slot.create!(position_id: Position::TRAINING, begins: 10.days.ago,
                                 ends: 10.days.ago + 4.hours, active: true)
    PersonSlot.create!(person_id: @ranger.id, slot_id: training_slot.id)
    TraineeStatus.create!(person_id: @ranger.id, slot_id: training_slot.id, status: TraineeStatus::STATUS_PASSED)
    PersonAgreement.create!(person_id: @ranger.id, year: Current.year,
                            agreement_tag: Document::RADIO_CHECKOUT_AGREEMENT_TAG)

    long_title = "Vehicle Maintenance Lead - Pre-Event Ops"
    long_pos = Position.create!(title: long_title, active: true, no_training_required: true)
    PersonPosition.create!(person_id: @ranger.id, position_id: long_pos.id)
    entry = Timesheet.new(person_id: @ranger.id, position_id: long_pos.id,
                          on_duty: 6.hours.ago - 10.minutes, review_status: Timesheet::STATUS_UNVERIFIED)
    entry.save!(validate: false)
    radio = Asset.create!(barcode: "12345678901", type: Asset::TYPE_RADIO, year: Current.year, shift_only: true)
    PersonAsset.create!(person_id: @ranger.id, asset_id: radio.id, checked_out: 6.hours.ago)

    sign_in(@operator)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 1180, height: 820,
                                                                           deviceScaleFactor: 1, mobile: false)
    visit hq_shift_manage_path(@ranger)
    close_dialog
    wait_for_controller "hq-shift", HQ_SHIFT

    steps = [
      ["on_duty", "End Shift", /Are you finished with your #{Regexp.escape(long_title)} shift\?/],
      ["confirm", "Yes, Mark Correct", /on #{Regexp.escape(long_title)}\. Is that right\?/],
      ["collect", "Check In Radio 12345678901", /May I have radio 12345678901 back\?/],
      ["pog", "Record Meal Pog", /Give #{Regexp.escape(@ranger.callsign)} 1 meal pog\./],
      ["ask_done", "Yes, Done for the Year", /Are you done rangering for this year\?/],
      ["ready", "Mark Off Site", /Thank you for rangering this year!/]
    ]

    steps.each do |name, button_label, expected_text|
      assert_selector "#hq-stage", text: expected_text
      assert_primary_inside_stage_and_single_row(name)
      assert_stage_body_no_horizontal_scroll(name)
      assert_stage_fits_content(name)
      wait_until_not_held
      find("#hq-stage .btn-primary", text: button_label).click
    end

    assert_selector "#hq-stage", text: /#{Regexp.escape(@ranger.callsign)} is checked out for the year\./
    assert_selector "#hq-stage .btn-primary", text: "Next Person"
    assert_primary_inside_stage_and_single_row("off_site")
    assert_stage_body_no_horizontal_scroll("off_site")
    assert_not @ranger.reload.on_site
    assert_equal 1, PersonPog.where(person_id: @ranger.id, timesheet_id: entry.id).count

    # Also verify pog history (form=pogs) and leaving (with longest primary "Start with Timesheet Review")
    # keep a single-row footer and zero horizontal overflow at 1180x820.
    @ranger.update_columns(on_site: true)
    visit hq_shift_manage_path(@ranger, task: :pogs, form: "pogs")
    assert_selector "#hq-stage .btn-primary", text: "Back to Meals & Showers"
    assert_primary_inside_stage_and_single_row("pogs history")
    assert_stage_body_no_horizontal_scroll("pogs history")

    past_unverified = Timesheet.new(person_id: @ranger.id, position_id: long_pos.id,
                                    on_duty: 2.days.ago, off_duty: 2.days.ago + 6.hours,
                                    review_status: Timesheet::STATUS_UNVERIFIED)
    past_unverified.save!(validate: false)
    visit hq_shift_manage_path(@ranger, task: :site, said: "leaving")
    assert_selector "#hq-stage .btn-primary", text: "Start with Timesheet Review"
    assert_primary_inside_stage_and_single_row("leaving")
    assert_stage_body_no_horizontal_scroll("leaving")
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  # The page keeps its real height here (no arm_morph_tracking), so a button below the
  # screen or a page that jumps shows. The account note and the training alert push the
  # panel down; without them it fits with no scrolling at all.
  test "a long message that arrives in place keeps the main button on the screen and the page still" do
    PersonAgreement.create!(person_id: @ranger.id, year: Current.year,
                            agreement_tag: Document::RADIO_CHECKOUT_AGREEMENT_TAG)
    Timesheet.new(person_id: @ranger.id, position_id: @first_position.id, on_duty: 5.minutes.ago,
                  review_status: Timesheet::STATUS_UNVERIFIED).save!(validate: false)
    sign_in(@operator)

    walk_messages_in_place("notes 1180", 1180, 820)

    PersonBanner.where(person_id: @ranger.id).delete_all
    trained = Slot.create!(position_id: Position::TRAINING, begins: 10.days.ago, ends: 10.days.ago + 4.hours, active: true)
    PersonSlot.create!(person_id: @ranger.id, slot_id: trained.id)
    TraineeStatus.create!(person_id: @ranger.id, slot_id: trained.id, status: TraineeStatus::STATUS_PASSED)
    walk_messages_in_place("clear 1180", 1180, 820)
    assert_equal 0, drawer_scroll_top
    walk_messages_in_place("clear 820", 820, 1180)
    assert_equal 0, drawer_scroll_top
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "a quick second tap is held on a plain link as on a button" do
    Timesheet.new(person_id: @ranger.id, position_id: @first_position.id, on_duty: 2.days.ago,
                  off_duty: 2.days.ago + 6.hours, review_status: Timesheet::STATUS_UNVERIFIED).save!(validate: false)
    sign_in(@operator)
    visit hq_shift_manage_path(@ranger)
    close_dialog
    wait_for_controller "hq-shift", HQ_SHIFT
    assert_selector "#hq-stage a:not(.btn)", text: "Add a missing timesheet request"

    wait_until_not_held
    # Read on the link itself: past the stage's hold, ahead of Turbo's own preventDefault.
    held = page.evaluate_script(<<~JS)
      (() => {
        const link = document.querySelector("#hq-stage a:not(.btn)")
        const stopped = []
        link.addEventListener("click", event => {
          stopped.push(event.defaultPrevented)
          event.preventDefault()
          event.stopPropagation()
        })
        const tap = () => link.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true, detail: 1 }))
        tap()
        tap()
        return stopped
      })()
    JS
    assert_equal [false, true], held
  end

  test "leave-page warnings fire only for an unstarted imminent shift or a typed barcode" do
    PersonAgreement.create!(person_id: @ranger.id, year: Current.year,
                            agreement_tag: Document::RADIO_CHECKOUT_AGREEMENT_TAG)
    slot = Slot.create!(position_id: @first_position.id, begins: 30.minutes.from_now,
                        ends: 6.hours.from_now, description: "Swing",
                        timezone: Time.zone.name, max: 10, active: true)
    PersonSlot.create!(person_id: @ranger.id, slot_id: slot.id)

    sign_in(@operator)
    visit hq_shift_manage_path(@ranger)
    close_dialog
    wait_for_controller "hq-shift", HQ_SHIFT

    # Same-page task link never warns.
    find("nav a[data-task='gear']").click
    assert_no_selector "dialog[open]"
    assert_selector "nav a[data-task='gear'][aria-current='true']"

    # Both an unstarted imminent shift AND a typed barcode: asks about the shift first and mentions the barcode.
    fill_in "checkout-barcode", with: "1142"
    click_link "Messages"
    assert_selector "dialog[open]", text: /No Shift Started/
    assert_selector "dialog[open]", text: /The barcode that was entered is not checked out either\./
    within("dialog[open]") { click_button "Stay on Page" }
    assert_no_selector "dialog[open]"

    # Clearing the barcode leaves just the shift warning; Stay keeps us here.
    fill_in "checkout-barcode", with: ""
    click_link "Messages"
    assert_selector "dialog[open]", text: /No Shift Started/
    assert_no_selector "dialog[open]", text: /The barcode that was entered/
    within("dialog[open]") { click_button "Stay on Page" }
    assert_no_selector "dialog[open]"

    # Confirming Leave Page lands on the other page, asked once (base leaveConfirmed).
    click_link "Messages"
    assert_selector "dialog[open]", text: /No Shift Started/
    within("dialog[open]") { click_button "Leave Page" }
    assert_no_selector "dialog[open]"
    assert_current_path hq_messages_path(@ranger), ignore_query: true

    # Back on shift-manage with no sign-up within 60 minutes (off duty): leaves with no question.
    PersonSlot.where(person_id: @ranger.id).delete_all
    visit hq_shift_manage_path(@ranger)
    wait_for_controller "hq-shift", HQ_SHIFT
    click_link "Messages"
    assert_no_selector "dialog[open]"
    assert_current_path hq_messages_path(@ranger), ignore_query: true

    # Revisit with imminent slot, start the shift, then test Barcode Not Checked Out warning.
    PersonSlot.create!(person_id: @ranger.id, slot_id: slot.id)
    visit hq_shift_manage_path(@ranger, task: :shift)
    wait_for_controller "hq-shift", HQ_SHIFT
    within("#hq-stage") { click_link "Start Shift" }
    assert_selector "nav a[data-task='gear'][aria-current='true']"

    # Typing a barcode raises "Barcode Not Checked Out"; declining focuses #checkout-barcode.
    fill_in "checkout-barcode", with: "1142"
    click_link "Messages"
    assert_selector "dialog[open]", text: /Barcode Not Checked Out/
    within("dialog[open]") { click_button "Stay on Page" }
    assert_no_selector "dialog[open]"
    assert_eventually("expected #checkout-barcode focused after declining leave-page warning") do
      page.evaluate_script("document.activeElement?.id") == "checkout-barcode"
    end

    # Clearing the barcode lets the worker leave without any warning (on-duty never warns).
    fill_in "checkout-barcode", with: ""
    click_link "Messages"
    assert_no_selector "dialog[open]"
    assert_current_path hq_messages_path(@ranger), ignore_query: true
  end

  private

  def click_on(...)
    wait_until_not_held
    super
  end

  def click_link(...)
    wait_until_not_held
    super
  end

  def click_button(...)
    wait_until_not_held
    super
  end

  def wait_until_not_held
    page.document.synchronize do
      held = page.evaluate_script(<<~JS)
        (() => {
          const el = document.querySelector(#{HQ_SHIFT.to_json})
          const ctrl = el && window.Stimulus?.getControllerForElementAndIdentifier(el, "hq-shift")
          return !!ctrl?.held
        })()
      JS
      raise Capybara::ExpectationNotMet, "hq-shift is still held" if held
    end
  end

  def arm_morph_tracking
    page.execute_script(<<~JS)
      document.querySelector(#{HQ_SHIFT.to_json}).kept = true
      const sheet = new CSSStyleSheet()
      sheet.replaceSync(".drawer-content { overflow-anchor: none; } .drawer-content main { min-height: 3000px; }")
      document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet]
    JS
  end

  def scroll_to_center(selector)
    page.execute_script(<<~JS)
      document.querySelector(#{selector.to_json}).scrollIntoView({ block: "center", behavior: "instant" })
    JS
  end

  def drawer_scroll_top
    page.evaluate_script("document.querySelector('.drawer-content').scrollTop")
  end

  def history_length
    page.evaluate_script("window.history.length")
  end

  # Below the content there is only the body's padding and the last block's margin.
  def assert_stage_fits_content(context)
    spare = page.evaluate_script(<<~JS)
      (() => {
        const body = document.querySelector("#hq-stage > div[id^='hq-stage-body-']")
        const content = document.createRange()
        content.selectNodeContents(body)
        return Math.round(body.getBoundingClientRect().bottom - content.getBoundingClientRect().bottom)
      })()
    JS
    assert_includes 0..40, spare, "blank space under the panel's content (#{context})"
  end

  def assert_primary_on_screen(context)
    bottom, height = page.evaluate_script(<<~JS)
      [Math.round(document.querySelector("#hq-stage .btn-primary").getBoundingClientRect().bottom), window.innerHeight]
    JS
    assert_operator bottom, :<=, height, "primary button fell below the screen (#{context})"
  end

  # Radio step -> a long message -> a short one -> the last task, each pressed in place.
  def walk_messages_in_place(name, width, height)
    sender = person(:retired_ranger)
    long_body = (1..24).map { |i| "Paragraph #{i}: meet at HQ window before muster." }.join("\n\n")
    { "Long #{name}" => long_body, "Short #{name}" => "Short note." }.each_with_index do |(subject, body), index|
      PersonMessage.create!(message_type: PersonMessage::MESSAGE_TYPE_CONTACT, person_id: @ranger.id,
                            creator_person_id: sender.id, sender_person_id: sender.id,
                            sender_type: PersonMessage::SENDER_TYPE_PERSON,
                            subject:, body:, created_at: (3 - index).hours.ago)
    end
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width:, height:,
                                                                           deviceScaleFactor: 1, mobile: false)
    visit hq_shift_manage_path(@ranger)
    close_dialog if page.has_css?("dialog[open]", wait: 1)
    wait_for_controller "hq-shift", HQ_SHIFT
    assert_selected_line("gear")
    assert_primary_on_screen("radio step, #{name}")
    top = stage_top

    { "No Radio Needed" => "Long #{name}", "Mark As Delivered" => "Short #{name}" }.each do |button, subject|
      within("#hq-stage") { click_link button }
      assert_selector "#hq-stage", text: subject
      assert_primary_on_screen(subject)
      assert_equal top, stage_top, "the page moved (#{subject})"
    end
    within("#hq-stage") { click_link "Mark As Delivered" }
    assert_selector "nav a[data-task='messages']", text: /None to deliver/
    assert_equal top, stage_top, "the page moved after the last message (#{name})"
  end

  def stage_top
    page.evaluate_script("Math.round(document.getElementById('hq-stage').getBoundingClientRect().top)")
  end

  def assert_selected_line(task_key)
    assert_selector "nav[aria-label='Tasks'] a[data-task='#{task_key}'][aria-current='true']"
    assert_selector "nav[aria-label='Tasks'] a[aria-current='true']", count: 1
    border = page.evaluate_script(<<~JS)
      getComputedStyle(document.querySelector("nav[aria-label='Tasks'] a[data-task='#{task_key}']")).borderLeftWidth
    JS
    assert_equal "4px", border, "expected selected task #{task_key} to keep its 4px primary border"
  end

  def assert_in_place(expected_scroll, expected_history, context)
    assert_equal true, page.evaluate_script("document.querySelector(#{HQ_SHIFT.to_json})?.kept"),
                 "expected hq-shift element to survive morph #{context}"
    assert_equal expected_scroll, drawer_scroll_top, "expected scrollTop to stay unchanged #{context}"
    assert_equal expected_history, history_length, "expected history.length not to grow #{context}"
  end

  def assert_primary_inside_stage_and_single_row(context)
    metrics = page.evaluate_script(<<~JS)
      (() => {
        const stage = document.getElementById("hq-stage").getBoundingClientRect()
        const primary = document.querySelector("#hq-stage .btn-primary").getBoundingClientRect()
        const footer = document.querySelector("#hq-stage .btn-primary").parentElement
        const controls = [...footer.querySelectorAll("a, button, input[type='submit']")]
          .map(el => el.getBoundingClientRect())
        const centers = controls.map(r => Math.round(r.top + r.height / 2))
        return {
          stageRight: Math.round(stage.right),
          primaryRight: Math.round(primary.right),
          centerSpread: centers.length ? Math.max(...centers) - Math.min(...centers) : 0
        }
      })()
    JS
    assert_operator metrics["primaryRight"], :<=, metrics["stageRight"],
                    "primary button overflowed stage right edge (#{context})"
    assert_operator metrics["centerSpread"], :<=, 4,
                    "footer button row wrapped onto multiple lines (#{context})"
  end

  def assert_stage_body_no_scroll(context)
    dims = page.evaluate_script(<<~JS)
      (() => {
        const el = document.querySelector("#hq-stage > div[id^='hq-stage-body-']")
        return { scrollHeight: el.scrollHeight, clientHeight: el.clientHeight }
      })()
    JS
    assert_equal dims["clientHeight"], dims["scrollHeight"],
                 "expected stage body not to scroll (#{context}): #{dims.inspect}"
  end

  def assert_stage_body_no_horizontal_scroll(context)
    dims = page.evaluate_script(<<~JS)
      (() => {
        const el = document.querySelector("#hq-stage > div[id^='hq-stage-body-']")
        return { scrollWidth: el.scrollWidth, clientWidth: el.clientWidth }
      })()
    JS
    assert_operator dims["scrollWidth"], :<=, dims["clientWidth"],
                    "expected stage body not to scroll horizontally (#{context}): #{dims.inspect}"
  end

  # Nothing is picked yet, so the width comes from the list, not from the choice shown.
  def assert_select_fits_longest_option(selector)
    width, needed = page.evaluate_script(<<~JS)
      (() => {
        const select = document.querySelector(#{selector.to_json})
        const style = getComputedStyle(select)
        const ruler = document.createElement("canvas").getContext("2d")
        ruler.font = style.font
        const widest = Math.max(...[...select.options].map(option => ruler.measureText(option.text).width))
        return [select.offsetWidth, widest + parseFloat(style.paddingLeft) + parseFloat(style.paddingRight)]
      })()
    JS
    assert_in_delta needed, width, 6, "the select is not as wide as its longest option and its arrow"
  end

  def assert_barcode_ready(context)
    assert_eventually("expected #checkout-barcode empty and focused (#{context})") do
      page.evaluate_script(<<~JS)
        (() => {
          const el = document.getElementById("checkout-barcode")
          return !!el && el.value === "" && document.activeElement === el
        })()
      JS
    end
  end
end
