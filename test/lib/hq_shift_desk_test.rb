# frozen_string_literal: true

require "test_helper"

# Unit tests for HqShiftDesk — covers all 20 mockup moments in
# .scratch/hq-shift-layouts/tools/scenes.rb, every remaining table row,
# skipping/wrapping, time & pog thresholds, radio accounting rules, and
# untrusted URL parameters. Uses plain structs so no database queries run.
class HqShiftDeskTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers

  FakePerson = Data.define(:callsign, :on_site, :applicant, :workable) do
    def is_applicant? = applicant

    def can_work? = workable
  end

  FakePosition = Data.define(:id, :title)

  FakeEntry = Struct.new(:id, :position_id, :position, :on_duty, :off_duty,
                         :review_status, :slot_id, :previous_timesheet_id, keyword_init: true) do
    def duration
      ((off_duty || Current.time) - on_duty).to_i
    end

    def verification_required?
      [Timesheet::STATUS_UNVERIFIED, Timesheet::STATUS_APPROVED, Timesheet::STATUS_REJECTED].include?(review_status)
    end
  end

  FakeGroup = Data.define(:id)
  FakeAsset = Data.define(:type, :barcode, :shift_only, :asset_group_id)
  FakePersonAsset = Data.define(:id, :asset, :checked_out, :checked_in)
  FakeEventInfo = Data.define(:event_radio_count, :shift_radio_count, :radio_groups,
                              :signed_radio_checkout_agreement)
  FakePog = Data.define(:pog, :status, :timesheet_id)

  DIRT = FakePosition.new(id: Position::DIRT, title: "Dirt")
  TECH = FakePosition.new(id: 901, title: "Tech On Call")
  BURN = FakePosition.new(id: Position::BURN_PERIMETER, title: "Burn Perimeter")
  MENTOR = FakePosition.new(id: Position::MENTOR, title: "Mentor")

  setup do
    travel_to Time.zone.local(2026, 8, 30, 17, 25, 0)
    Current.reset
  end

  teardown do
    Current.reset
    travel_back
  end

  # --- The 20 mockup moments ------------------------------------------------

  test "moment in-1: deliver the messages" do
    desk = build_desk(undelivered_count: 2, timesheets: [past_unverified], slots: imminent_dirt_slots,
                      from: :messages)

    assert_scene desk,
                 stage: :messages, next_key: :messages,
                 duty: ["Off Duty", "Next sign-up: Dirt, today at 18:00"],
                 tasks: {
                   messages: [:open, "2 to deliver", :messages],
                   review: [:open, "1 entry to review", :review],
                   shift: [:open, "Dirt starts at 18:00", :start],
                   gear: [:open, "Give 1 shift radio", :give],
                   pogs: [:later, "At the end of the shift", :pogs_later],
                   site: [:later, "Has more sign-ups", :site_later]
                 }
  end

  test "moment in-1b: the second message" do
    desk = build_desk(undelivered_count: 1, timesheets: [past_unverified], slots: imminent_dirt_slots,
                      from: :messages)

    assert_scene desk,
                 stage: :messages, next_key: :messages,
                 duty: ["Off Duty", "Next sign-up: Dirt, today at 18:00"],
                 tasks: {
                   messages: [:open, "1 to deliver", :messages],
                   review: [:open, "1 entry to review", :review],
                   shift: [:open, "Dirt starts at 18:00", :start],
                   gear: [:open, "Give 1 shift radio", :give],
                   pogs: [:later, "At the end of the shift", :pogs_later],
                   site: [:later, "Has more sign-ups", :site_later]
                 }
  end

  test "moment in-2: review a past entry" do
    desk = build_desk(timesheets: [past_unverified], slots: imminent_dirt_slots)

    assert_scene desk,
                 stage: :review, next_key: :review,
                 duty: ["Off Duty", "Next sign-up: Dirt, today at 18:00"],
                 tasks: {
                   messages: [:done, "None to deliver", :messages_none],
                   review: [:open, "1 entry to review", :review],
                   shift: [:open, "Dirt starts at 18:00", :start],
                   gear: [:open, "Give 1 shift radio", :give],
                   pogs: [:later, "At the end of the shift", :pogs_later],
                   site: [:later, "Has more sign-ups", :site_later]
                 }
  end

  test "moment in-3: a sign-up starts within 60 minutes" do
    desk = build_desk(slots: imminent_dirt_slots)

    assert_scene desk,
                 stage: :shift, next_key: :shift,
                 duty: ["Off Duty", "Next sign-up: Dirt, today at 18:00"],
                 tasks: {
                   messages: [:done, "None to deliver", :messages_none],
                   review: [:done, "All reviewed", :review_none],
                   shift: [:open, "Dirt starts at 18:00", :start],
                   gear: [:open, "Give 1 shift radio", :give],
                   pogs: [:later, "At the end of the shift", :pogs_later],
                   site: [:later, "Has more sign-ups", :site_later]
                 }
  end

  test "moment in-3b: no sign-up in the next 60 minutes" do
    tomorrow = shift_slot(id: 20, position: DIRT, begins: Time.zone.local(2026, 8, 31, 12, 0, 0))
    desk = build_desk(slots: Scheduling::Query::StartingSlots.new(upcoming: [tomorrow]))

    assert_scene desk,
                 stage: :shift, next_key: :shift,
                 duty: ["Off Duty", "Next sign-up: Dirt, tomorrow at 12:00"],
                 tasks: {
                   messages: [:done, "None to deliver", :messages_none],
                   review: [:done, "All reviewed", :review_none],
                   shift: [:open, "Ask which position", :start_pick],
                   gear: [:open, "Give 1 shift radio", :give],
                   pogs: [:later, "At the end of the shift", :pogs_later],
                   site: [:later, "Has more sign-ups", :site_later]
                 }
  end

  test "moment in-4: hand out a radio" do
    on_duty = make_entry(id: 10, position: DIRT, on_duty: Time.zone.local(2026, 8, 30, 17, 25, 0),
                         off_duty: nil, slot_id: 10)
    tomorrow = shift_slot(id: 20, position: DIRT, begins: Time.zone.local(2026, 8, 31, 12, 0, 0))
    desk = build_desk(on_duty_entry: on_duty, timesheets: [on_duty], from: :shift,
                      slots: Scheduling::Query::StartingSlots.new(upcoming: [tomorrow]))

    assert_scene desk,
                 stage: :gear, next_key: :gear,
                 duty: ["On Duty: Dirt", "Since 17:25"],
                 tasks: {
                   messages: [:done, "None to deliver", :messages_none],
                   review: [:done, "All reviewed", :review_none],
                   shift: [:done, "Dirt started at 17:25", :on_duty],
                   gear: [:open, "Give 1 shift radio", :give],
                   pogs: [:later, "At the end of the shift", :pogs_later],
                   site: [:later, "Has more sign-ups", :site_later]
                 }
  end

  test "moment in-5: check-in finished" do
    on_duty = make_entry(id: 10, position: DIRT, on_duty: Time.zone.local(2026, 8, 30, 17, 25, 0),
                         off_duty: nil, slot_id: 10)
    tomorrow = shift_slot(id: 20, position: DIRT, begins: Time.zone.local(2026, 8, 31, 12, 0, 0))
    desk = build_desk(on_duty_entry: on_duty, timesheets: [on_duty], from: :shift,
                      slots: Scheduling::Query::StartingSlots.new(upcoming: [tomorrow]),
                      assets: [shift_radio("1142")])

    assert_scene desk,
                 stage: :gear, next_key: nil,
                 duty: ["On Duty: Dirt", "Since 17:25"],
                 tasks: {
                   messages: [:done, "None to deliver", :messages_none],
                   review: [:done, "All reviewed", :review_none],
                   shift: [:done, "Dirt started at 17:25", :on_duty],
                   gear: [:done, "Shift radio 1142 out", :gear_out],
                   pogs: [:later, "At the end of the shift", :pogs_later],
                   site: [:later, "Has more sign-ups", :site_later]
                 }
  end

  test "moment out-1: end the shift" do
    travel_to Time.zone.local(2026, 8, 31, 0, 12, 0)
    on_duty = make_entry(id: 10, position: DIRT, on_duty: Time.zone.local(2026, 8, 30, 18, 2, 0), off_duty: nil)
    desk = build_desk(on_duty_entry: on_duty, timesheets: [on_duty],
                      assets: [shift_radio("1142", checked_out: on_duty.on_duty)])

    assert_scene desk,
                 stage: :shift, next_key: :shift,
                 duty: ["On Duty: Dirt", "Since 18:02 · 6 hours 10 mins"],
                 tasks: {
                   messages: [:done, "None to deliver", :messages_none],
                   review: [:done, "All reviewed", :review_none],
                   shift: [:open, "On Dirt, 6 hours 10 mins", :on_duty],
                   gear: [:open, "Collect shift radio 1142", :collect],
                   pogs: [:later, "At the end of the shift", :pogs_later],
                   site: [:later, "No more sign-ups", :site_later]
                 }
  end

  test "moment out-2: confirm the hours and position" do
    travel_to Time.zone.local(2026, 8, 31, 0, 12, 0)
    ended = ended_dirt(review_status: Timesheet::STATUS_UNVERIFIED)
    desk = build_desk(ended_entry: ended, timesheets: [ended], assets: [shift_radio("1142")])

    assert_scene desk,
                 stage: :shift, next_key: :shift,
                 duty: ["Off Duty", "Dirt ended at 00:12 · 6 hours 10 mins"],
                 tasks: {
                   messages: [:done, "None to deliver", :messages_none],
                   review: [:done, "All reviewed", :review_none],
                   shift: [:open, "Confirm 6 hours 10 mins", :confirm],
                   gear: [:open, "Collect shift radio 1142", :collect],
                   pogs: [:open, "Give 1 meal pog", :pog],
                   site: [:open, "Ask if done for the year", :ask_done]
                 }
    assert_equal ended, desk.entry_to_confirm
    assert_empty desk.entries_to_review
  end

  test "moment out-2b: a correction in place keeps the pre-form status line" do
    travel_to Time.zone.local(2026, 8, 31, 0, 12, 0)
    ended = ended_dirt(review_status: Timesheet::STATUS_UNVERIFIED)
    desk = build_desk(ended_entry: ended, timesheets: [ended], assets: [shift_radio("1142")])

    assert_scene desk,
                 stage: :shift, next_key: :shift,
                 duty: ["Off Duty", "Dirt ended at 00:12 · 6 hours 10 mins"],
                 tasks: {
                   messages: [:done, "None to deliver", :messages_none],
                   review: [:done, "All reviewed", :review_none],
                   shift: [:open, "Confirm 6 hours 10 mins", :confirm],
                   gear: [:open, "Collect shift radio 1142", :collect],
                   pogs: [:open, "Give 1 meal pog", :pog],
                   site: [:open, "Ask if done for the year", :ask_done]
                 }
  end

  test "moment out-3: collect the radio" do
    travel_to Time.zone.local(2026, 8, 31, 0, 12, 0)
    ended = ended_dirt(review_status: Timesheet::STATUS_VERIFIED)
    desk = build_desk(ended_entry: ended, timesheets: [ended], assets: [shift_radio("1142")])

    assert_scene desk,
                 stage: :gear, next_key: :gear,
                 duty: ["Off Duty", "Dirt ended at 00:12 · 6 hours 10 mins"],
                 tasks: {
                   messages: [:done, "None to deliver", :messages_none],
                   review: [:done, "All reviewed", :review_none],
                   shift: [:done, "Dirt, 6 hours 10 mins", :ended],
                   gear: [:open, "Collect shift radio 1142", :collect],
                   pogs: [:open, "Give 1 meal pog", :pog],
                   site: [:open, "Ask if done for the year", :ask_done]
                 }
  end

  test "moment out-4: a meal pog is due" do
    travel_to Time.zone.local(2026, 8, 31, 0, 12, 0)
    ended = ended_dirt(review_status: Timesheet::STATUS_VERIFIED)
    desk = build_desk(ended_entry: ended, timesheets: [ended], returned_assets: [returned_shift_radio("1142")])

    assert_scene desk,
                 stage: :pogs, next_key: :pogs,
                 duty: ["Off Duty", "Dirt ended at 00:12 · 6 hours 10 mins"],
                 tasks: {
                   messages: [:done, "None to deliver", :messages_none],
                   review: [:done, "All reviewed", :review_none],
                   shift: [:done, "Dirt, 6 hours 10 mins", :ended],
                   gear: [:done, "Everything returned", :gear_out],
                   pogs: [:open, "Give 1 meal pog", :pog],
                   site: [:open, "Ask if done for the year", :ask_done]
                 }
  end

  test "moment out-4b: the person has a meal pass" do
    travel_to Time.zone.local(2026, 8, 31, 0, 12, 0)
    ended = ended_dirt(review_status: Timesheet::STATUS_VERIFIED)
    desk = build_desk(ended_entry: ended, timesheets: [ended], has_meal_pass: true,
                      returned_assets: [returned_shift_radio("1142")])

    assert_scene desk,
                 stage: :pogs, next_key: :site,
                 duty: ["Off Duty", "Dirt ended at 00:12 · 6 hours 10 mins"],
                 tasks: {
                   messages: [:done, "None to deliver", :messages_none],
                   review: [:done, "All reviewed", :review_none],
                   shift: [:done, "Dirt, 6 hours 10 mins", :ended],
                   gear: [:done, "Everything returned", :gear_out],
                   pogs: [:none, "No pog: has a meal pass", :meal_pass],
                   site: [:open, "Ask if done for the year", :ask_done]
                 }
  end

  test "moment out-5: ask if they are done for the year" do
    travel_to Time.zone.local(2026, 8, 31, 0, 12, 0)
    ended = ended_dirt(review_status: Timesheet::STATUS_VERIFIED)
    pog = FakePog.new(pog: PersonPog::POG_MEAL, status: PersonPog::STATUS_ISSUED, timesheet_id: ended.id)
    desk = build_desk(ended_entry: ended, timesheets: [ended], pogs: [pog],
                      returned_assets: [returned_shift_radio("1142")])

    assert_scene desk,
                 stage: :site, next_key: :site,
                 duty: ["Off Duty", "Dirt ended at 00:12 · 6 hours 10 mins"],
                 tasks: {
                   messages: [:done, "None to deliver", :messages_none],
                   review: [:done, "All reviewed", :review_none],
                   shift: [:done, "Dirt, 6 hours 10 mins", :ended],
                   gear: [:done, "Everything returned", :gear_out],
                   pogs: [:done, "1 meal pog given", :pog],
                   site: [:open, "Ask if done for the year", :ask_done]
                 }
  end

  test "moment out-6: mark off site" do
    travel_to Time.zone.local(2026, 8, 31, 0, 12, 0)
    ended = ended_dirt(review_status: Timesheet::STATUS_VERIFIED)
    pog = FakePog.new(pog: PersonPog::POG_MEAL, status: PersonPog::STATUS_ISSUED, timesheet_id: ended.id)
    desk = build_desk(ended_entry: ended, timesheets: [ended], pogs: [pog],
                      returned_assets: [returned_shift_radio("1142")], said: "leaving")

    assert_scene desk,
                 stage: :site, next_key: :site,
                 duty: ["Off Duty", "Dirt ended at 00:12 · 6 hours 10 mins"],
                 tasks: {
                   messages: [:done, "None to deliver", :messages_none],
                   review: [:done, "All reviewed", :review_none],
                   shift: [:done, "Dirt, 6 hours 10 mins", :ended],
                   gear: [:done, "Everything returned", :gear_out],
                   pogs: [:done, "1 meal pog given", :pog],
                   site: [:open, "Ready to mark off site", :ready]
                 }
  end

  test "moment out-7: finished, off site" do
    travel_to Time.zone.local(2026, 8, 31, 0, 16, 0)
    ended = ended_dirt(review_status: Timesheet::STATUS_VERIFIED)
    pog = FakePog.new(pog: PersonPog::POG_MEAL, status: PersonPog::STATUS_ISSUED, timesheet_id: ended.id)
    desk = build_desk(person: make_person(on_site: false), ended_entry: ended, timesheets: [ended], pogs: [pog],
                      returned_assets: [returned_shift_radio("1142")])

    assert_scene desk,
                 stage: :site, next_key: nil,
                 duty: ["Off Site", nil],
                 tasks: {
                   messages: [:done, "None to deliver", :messages_none],
                   review: [:done, "All reviewed", :review_none],
                   shift: [:done, "Dirt, 6 hours 10 mins", :ended],
                   gear: [:done, "Everything returned", :gear_out],
                   pogs: [:done, "1 meal pog given", :pog],
                   site: [:done, "Marked off site", :off_site]
                 }
  end

  test "moment out-8: finished, coming back" do
    travel_to Time.zone.local(2026, 8, 31, 0, 12, 0)
    ended = ended_dirt(review_status: Timesheet::STATUS_VERIFIED)
    pog = FakePog.new(pog: PersonPog::POG_MEAL, status: PersonPog::STATUS_ISSUED, timesheet_id: ended.id)
    desk = build_desk(ended_entry: ended, timesheets: [ended], pogs: [pog],
                      returned_assets: [returned_shift_radio("1142")], said: "coming_back")

    assert_scene desk,
                 stage: :site, next_key: nil,
                 duty: ["Off Duty", "Dirt ended at 00:12 · 6 hours 10 mins"],
                 tasks: {
                   messages: [:done, "None to deliver", :messages_none],
                   review: [:done, "All reviewed", :review_none],
                   shift: [:done, "Dirt, 6 hours 10 mins", :ended],
                   gear: [:done, "Everything returned", :gear_out],
                   pogs: [:done, "1 meal pog given", :pog],
                   site: [:done, "Coming back", :back]
                 }
  end

  test "moment walk-1: walk-up site check-out with items outstanding" do
    desk = build_desk(undelivered_count: 1, timesheets: [past_unverified],
                      event_info: make_event_info(event_radio_count: 1),
                      assets: [event_radio("2201")],
                      said: "leaving", task: :site)

    assert_scene desk,
                 stage: :site, next_key: :site,
                 duty: ["Off Duty", "No more sign-ups"],
                 tasks: {
                   messages: [:open, "1 to deliver", :messages],
                   review: [:open, "1 entry to review", :review],
                   shift: [:none, "Not on duty", :start_pick],
                   gear: [:open, "Collect event radio 2201", :collect],
                   pogs: [:none, "No shift just ended", :no_pog],
                   site: [:open, "3 items to clear first", :leaving]
                 }
    assert_equal [
      [:messages, "1 message to deliver"],
      [:review, "1 timesheet entry to review"],
      [:gear, "Event radio 2201 to collect"]
    ], desk.outstanding
  end

  test "moment split-1: before splitting keeps the on-duty status lines" do
    travel_to Time.zone.local(2026, 8, 30, 21, 40, 0)
    on_duty = make_entry(id: 10, position: TECH, on_duty: Time.zone.local(2026, 8, 30, 18, 2, 0), off_duty: nil)
    tomorrow = shift_slot(id: 20, position: DIRT, begins: Time.zone.local(2026, 8, 31, 12, 0, 0))
    desk = build_desk(on_duty_entry: on_duty, timesheets: [on_duty],
                      slots: Scheduling::Query::StartingSlots.new(upcoming: [tomorrow]),
                      assets: [shift_radio("1142", checked_out: on_duty.on_duty)])

    assert_scene desk,
                 stage: :shift, next_key: :shift,
                 duty: ["On Duty: Tech On Call", "Since 18:02 · 3 hours 38 mins"],
                 tasks: {
                   messages: [:done, "None to deliver", :messages_none],
                   review: [:done, "All reviewed", :review_none],
                   shift: [:open, "On Tech On Call, 3 hours 38 mins", :on_duty],
                   gear: [:open, "Collect shift radio 1142", :collect],
                   pogs: [:later, "At the end of the shift", :pogs_later],
                   site: [:later, "Has more sign-ups", :site_later]
                 }
  end

  test "moment split-2: confirm the entry that just ended" do
    travel_to Time.zone.local(2026, 8, 30, 21, 40, 0)
    previous = make_entry(id: 10, position: TECH,
                          on_duty: Time.zone.local(2026, 8, 30, 18, 2, 0),
                          off_duty: Time.zone.local(2026, 8, 30, 21, 40, 0),
                          review_status: Timesheet::STATUS_UNVERIFIED)
    on_duty = make_entry(id: 11, position: DIRT,
                         on_duty: Time.zone.local(2026, 8, 30, 21, 40, 0),
                         off_duty: nil, previous_timesheet_id: previous.id)
    tomorrow = shift_slot(id: 20, position: DIRT, begins: Time.zone.local(2026, 8, 31, 12, 0, 0))
    desk = build_desk(on_duty_entry: on_duty, timesheets: [previous, on_duty],
                      slots: Scheduling::Query::StartingSlots.new(upcoming: [tomorrow]),
                      assets: [shift_radio("1142")])

    assert_scene desk,
                 stage: :shift, next_key: :shift,
                 duty: ["On Duty: Dirt", "Since 21:40"],
                 tasks: {
                   messages: [:done, "None to deliver", :messages_none],
                   review: [:done, "All reviewed", :review_none],
                   shift: [:open, "Confirm Tech On Call", :confirm],
                   gear: [:none, "Dusty keeps radio 1142", :gear_out],
                   pogs: [:later, "At the end of the shift", :pogs_later],
                   site: [:later, "Has more sign-ups", :site_later]
                 }
    assert_equal previous, desk.entry_to_confirm
    assert_empty desk.entries_to_review
  end

  # --- Table rows not covered by a single moment ----------------------------

  test "task metadata matches the six tasks in order" do
    desk = build_desk

    assert_equal %i[messages review shift gear pogs site], desk.tasks.map(&:key)
    assert_equal ["Messages", "Timesheet Review", "Shift", "Radios & Gear", "Meals & Showers", "Site Check-Out"],
                 desk.tasks.map(&:title)
    assert_equal %w[envelope clipboard-check person-walking walkie-talkie utensils right-from-bracket],
                 desk.tasks.map(&:icon)
  end

  test "applicant gets no mailbox task even with undelivered count" do
    desk = build_desk(person: make_person(applicant: true), undelivered_count: 3)

    assert_task desk, :messages, :none, "No mailbox here", :messages_none
    assert_equal :shift, desk.stage.key
    assert_empty desk.outstanding
  end

  test "multiple entries to review pluralize properly" do
    second = make_entry(id: 2, position: DIRT,
                        on_duty: Time.zone.local(2026, 8, 29, 10, 0, 0),
                        off_duty: Time.zone.local(2026, 8, 29, 16, 0, 0),
                        review_status: Timesheet::STATUS_UNVERIFIED)
    desk = build_desk(timesheets: [past_unverified, second])

    assert_task desk, :review, :open, "2 entries to review", :review
    assert_equal 2, desk.entries_to_review.size
  end

  test "person who may not work gets not_allowed shift and nothing to give" do
    desk = build_desk(person: make_person(workable: false))

    assert_task desk, :shift, :none, "May not check in", :not_allowed
    assert_task desk, :gear, :none, "Nothing out", :gear_out
    assert_nil desk.radios_to_give
    assert_equal :site, desk.stage.key
    assert_nil desk.next_key
  end

  test "off site with explicit task puts that task on stage and leaves next_key nil" do
    desk = build_desk(person: make_person(on_site: false), task: :messages)

    assert_equal :messages, desk.stage.key
    assert_nil desk.next_key
    assert_task desk, :shift, :none, "Off site", :start_pick
    assert_task desk, :gear, :none, "Nothing out", :gear_out
  end

  test "leaving with a shift slot and no ended entry reads Not on duty" do
    desk = build_desk(slots: imminent_dirt_slots, said: "leaving")

    assert_task desk, :shift, :none, "Not on duty", :start
    assert_task desk, :gear, :done, "Everything returned", :gear_out
    assert_equal :site, desk.stage.key
  end

  test "Burn Perimeter on duty says may not need a radio and no_radio marks done" do
    on_duty = make_entry(id: 10, position: BURN, on_duty: 5.minutes.ago, off_duty: nil)
    burn_desk = build_desk(on_duty_entry: on_duty, timesheets: [on_duty], from: :shift)

    assert_task burn_desk, :gear, :none, "May not need a radio", :gear_out
    assert_nil burn_desk.radios_to_give
    assert_equal :gear, burn_desk.stage.key
    assert_nil burn_desk.next_key

    dirt_on_duty = make_entry(id: 11, position: DIRT, on_duty: 5.minutes.ago, off_duty: nil)
    no_radio_desk = build_desk(on_duty_entry: dirt_on_duty, timesheets: [dirt_on_duty], said: "no_radio")

    assert_task no_radio_desk, :gear, :done, "No radio needed", :gear_out
    assert_nil no_radio_desk.radios_to_give
  end

  test "own_meals covers Mentor, Sandman, and Gerlach Patrol while HQ_WINDOW_SANDMAN still gets a pog" do
    travel_to Time.zone.local(2026, 8, 31, 0, 12, 0)

    sandman = FakePosition.new(id: Position::SANDMAN, title: "Sandman")
    gerlach = FakePosition.new(id: Position::GERLACH_PATROL_LEAD, title: "Gerlach Patrol Lead")
    hq_sandman = FakePosition.new(id: Position::HQ_WINDOW_SANDMAN, title: "HQ Window Sandman")

    [
      [MENTOR, "The Mentors give the pogs", /Mentor shifts get their meal pogs/],
      [sandman, "Sandman gives the pogs", /Sandman shifts get their meal pogs/],
      [gerlach, "Eats at Bruno's", /Gerlach Patrol eats at Bruno's for free/]
    ].each do |position, expected_status, notice_pattern|
      ended_pos = make_entry(id: 10, position:,
                             on_duty: Time.zone.local(2026, 8, 30, 18, 0, 0),
                             off_duty: Time.zone.local(2026, 8, 31, 0, 10, 0),
                             review_status: Timesheet::STATUS_VERIFIED)
      desk = build_desk(ended_entry: ended_pos, timesheets: [ended_pos])
      assert_task desk, :pogs, :none, expected_status, :no_pog
      assert_equal 0, desk.pogs_due
      assert_match notice_pattern, desk.own_meals.notice

      on_duty_pos = make_entry(id: 11, position:, on_duty: 5.minutes.ago, off_duty: nil)
      on_duty_desk = build_desk(on_duty_entry: on_duty_pos, timesheets: [on_duty_pos])
      assert_match notice_pattern, on_duty_desk.own_meals.notice
    end

    hq_sandman_ended = make_entry(id: 12, position: hq_sandman,
                                  on_duty: Time.zone.local(2026, 8, 30, 18, 0, 0),
                                  off_duty: Time.zone.local(2026, 8, 31, 0, 10, 0),
                                  review_status: Timesheet::STATUS_VERIFIED)
    hq_sandman_desk = build_desk(ended_entry: hq_sandman_ended, timesheets: [hq_sandman_ended])
    assert_nil hq_sandman_desk.own_meals
    assert_equal 1, hq_sandman_desk.pogs_due
    assert_task hq_sandman_desk, :pogs, :open, "Give 1 meal pog", :pog

    ended = ended_dirt(review_status: Timesheet::STATUS_VERIFIED)
    returned = [returned_shift_radio("1142")]
    no_pog_desk = build_desk(ended_entry: ended, timesheets: [ended], returned_assets: returned, said: "no_pog")
    assert_task no_pog_desk, :pogs, :done, "No pog needed", :no_pog
    assert_equal :site, no_pog_desk.stage.key

    # Meal pass with no_pog said no longer stops the panel.
    pass_acknowledged = build_desk(ended_entry: ended, timesheets: [ended], returned_assets: returned,
                                   has_meal_pass: true, said: "no_pog")
    assert_task pass_acknowledged, :pogs, :none, "No pog: has a meal pass", :meal_pass
    assert_equal :site, pass_acknowledged.stage.key

    # Any truthy meal pass value counts as having a pass.
    truthy_pass = build_desk(ended_entry: ended, timesheets: [ended], returned_assets: returned,
                             has_meal_pass: "event")
    assert_task truthy_pass, :pogs, :none, "No pog: has a meal pass", :meal_pass
    assert_equal 0, truthy_pass.pogs_due
    assert_equal :pogs, truthy_pass.stage.key

    short_ended = make_entry(id: 11, position: DIRT,
                             on_duty: Time.zone.local(2026, 8, 30, 20, 34, 0),
                             off_duty: Time.zone.local(2026, 8, 31, 0, 12, 0),
                             review_status: Timesheet::STATUS_VERIFIED)
    short_desk = build_desk(ended_entry: short_ended, timesheets: [short_ended], returned_assets: returned)
    assert_task short_desk, :pogs, :none, "No pog: 3 hours 38 mins", :no_pog
    assert_equal 0, short_desk.pogs_due

    # Meal pass on a short shift does not stop the panel because no pog would be due.
    short_pass = build_desk(ended_entry: short_ended, timesheets: [short_ended], returned_assets: returned,
                            has_meal_pass: true)
    assert_task short_pass, :pogs, :none, "No pog: has a meal pass", :meal_pass
    assert_equal :site, short_pass.stage.key
  end

  test "outstanding includes on-duty, entry_to_confirm, non-radio and multi-item assets even when not leaving" do
    travel_to Time.zone.local(2026, 8, 31, 0, 12, 0)
    on_duty = make_entry(id: 10, position: DIRT, on_duty: 2.hours.ago, off_duty: nil)
    desk = build_desk(on_duty_entry: on_duty, timesheets: [on_duty],
                      assets: [shift_radio("1142"), gear_asset("3001", shift_only: false), event_radio("2201")])

    assert_equal [
      [:shift, "On duty with Dirt"],
      [:gear, "3 items to collect"]
    ], desk.outstanding

    ended = ended_dirt(review_status: Timesheet::STATUS_UNVERIFIED)
    single_desk = build_desk(ended_entry: ended, timesheets: [ended], said: "leaving")
    assert_equal [[:shift, "1 timesheet entry to review"]], single_desk.outstanding
    assert_task single_desk, :site, :open, "1 item to clear first", :leaving
  end

  test "non-radio asset collect, multi-item collect, split keeping two radios, and single/multi out" do
    travel_to Time.zone.local(2026, 8, 31, 0, 12, 0)
    ended = ended_dirt(review_status: Timesheet::STATUS_VERIFIED)

    gear_collect = build_desk(ended_entry: ended, timesheets: [ended],
                              assets: [gear_asset("3001", shift_only: true)])
    assert_task gear_collect, :gear, :open, "Collect Gear 3001", :collect

    temp_id = FakePersonAsset.new(id: 10,
                                  asset: FakeAsset.new(type: Asset::TYPE_TEMP_ID, barcode: "55",
                                                       shift_only: false, asset_group_id: nil),
                                  checked_out: 1.hour.ago, checked_in: nil)
    temp_out = build_desk(ended_entry: ended, timesheets: [ended], assets: [temp_id],
                          returned_assets: [returned_shift_radio("1142")])
    assert_task temp_out, :gear, :done, "Temporary BMID 55 out", :gear_out
    assert_equal [[:gear, "Temporary BMID 55 to collect"]], temp_out.outstanding

    temp_leaving = build_desk(ended_entry: ended, timesheets: [ended], assets: [temp_id], said: "leaving")
    assert_task temp_leaving, :gear, :open, "Collect Temporary BMID 55", :collect

    multi_collect = build_desk(ended_entry: ended, timesheets: [ended],
                               assets: [shift_radio("1142"), gear_asset("3001", shift_only: true),
                                        event_radio("2201")],
                               said: "leaving")
    assert_task multi_collect, :gear, :open, "Collect 3 items", :collect

    previous = make_entry(id: 10, position: TECH, on_duty: 3.hours.ago, off_duty: 5.minutes.ago,
                          review_status: Timesheet::STATUS_VERIFIED)
    split_entry = make_entry(id: 11, position: DIRT, on_duty: 5.minutes.ago, off_duty: nil,
                             previous_timesheet_id: previous.id)
    split_two = build_desk(on_duty_entry: split_entry, timesheets: [previous, split_entry],
                           event_info: make_event_info(shift_radio_count: 1),
                           assets: [shift_radio("1142", id: 1), shift_radio("1143", id: 2)])
    assert_task split_two, :gear, :none, "Dusty keeps 2 radios", :gear_out

    on_duty = make_entry(id: 12, position: DIRT, on_duty: 5.minutes.ago, off_duty: nil)
    two_out = build_desk(on_duty_entry: on_duty, timesheets: [on_duty],
                         event_info: make_event_info(shift_radio_count: 1),
                         assets: [shift_radio("1142", id: 1), shift_radio("1143", id: 2)])
    assert_task two_out, :gear, :done, "2 items out", :gear_out

    event_out = build_desk(on_duty_entry: on_duty, timesheets: [on_duty],
                           event_info: make_event_info(event_radio_count: 1),
                           assets: [event_radio("2201")])
    assert_task event_out, :gear, :done, "Event radio 2201 out", :gear_out
  end

  test "duty formats a sign-up beyond tomorrow using DateTimeHelper and respects slot_timezone" do
    later = shift_slot(id: 30, position: DIRT, begins: Time.zone.local(2026, 9, 2, 18, 0, 0),
                       timezone: "America/Los_Angeles")
    desk = build_desk(slots: Scheduling::Query::StartingSlots.new(upcoming: [later]))

    assert_equal ["Off Duty", "Next sign-up: Dirt, Wed Sep 2 @ 18:00"], desk.duty

    # At 22:30 Phoenix (UTC-7) on Aug 30 it is 01:30 EDT on Aug 31 in New York,
    # so a slot stamped 2026-08-31 02:00 America/New_York is "today at 02:00".
    travel_to Time.zone.local(2026, 8, 30, 22, 30, 0)
    eastern = shift_slot(id: 31, position: DIRT, begins: Time.zone.local(2026, 8, 31, 2, 0, 0),
                         timezone: "America/New_York")
    tz_desk = build_desk(slots: Scheduling::Query::StartingSlots.new(imminent: [eastern]))

    assert_equal ["Off Duty", "Next sign-up: Dirt, today at 02:00"], tz_desk.duty
    assert_task tz_desk, :shift, :open, "Dirt starts at 02:00", :start
  end

  test "shift_slot and more_sign_ups? exclude the ended or on-duty entry's slot" do
    slot = shift_slot(id: 10, position: DIRT, begins: Time.zone.local(2026, 8, 30, 18, 0, 0))
    other = shift_slot(id: 11, position: TECH, begins: Time.zone.local(2026, 8, 30, 18, 15, 0))

    ended = make_entry(id: 5, position: DIRT, on_duty: 2.hours.ago, off_duty: 5.minutes.ago,
                       review_status: Timesheet::STATUS_VERIFIED, slot_id: 10)
    only_same = build_desk(ended_entry: ended, timesheets: [ended],
                           slots: Scheduling::Query::StartingSlots.new(imminent: [slot]))
    assert_nil only_same.shift_slot
    assert_not only_same.more_sign_ups?

    with_next = build_desk(ended_entry: ended, timesheets: [ended],
                           slots: Scheduling::Query::StartingSlots.new(imminent: [slot, other]))
    assert_equal other, with_next.shift_slot
    assert_equal [other], with_next.imminent_slots
    assert with_next.more_sign_ups?
    assert_task with_next, :shift, :open, "Tech On Call starts at 18:15", :start
  end

  test "panel helper readers expose timing, next_task, next_key_after, said helpers, and held radio barcodes" do
    future_slot = shift_slot(id: 10, position: DIRT, begins: Time.zone.local(2026, 8, 30, 18, 0, 0))
    desk = build_desk(slots: Scheduling::Query::StartingSlots.new(imminent: [future_slot]), said: "no_radio")

    assert_equal "18:00", desk.shift_slot_clock_time
    assert_equal "18:00", desk.slot_clock_time_for(future_slot)
    assert_equal ["Starts", "In 35 minutes"], desk.shift_slot_timing
    assert_equal :shift, desk.next_task.key
    assert_equal :review, desk.next_key_after(:messages)
    assert_equal :messages, desk.next_key_after(:site)
    assert_equal "no_radio", desk.said_param
    assert_equal "no_radio,leaving", desk.said_with("leaving")
    assert_nil desk.said_without("no_radio")
    assert_equal "no_radio", build_desk(said: "no_radio,leaving").said_without("leaving")
    assert_equal Set["no_radio"], HqShiftDesk.parse_said("no_radio,bogus")
    assert_empty HqShiftDesk.parse_said("\xFF".b.force_encoding("UTF-8"))
    assert_empty HqShiftDesk.parse_said({ "a" => "b" })
    assert_not desk.leaving?
    assert desk.warn_no_shift_started?
    assert_equal 1, desk.remaining_sign_up_count
    assert_equal "Next sign-up: Dirt, today at 18:00", desk.next_sign_up_summary

    # Public asset_label with short: true for radios vs non-radios, and kept_asset_line.
    radio_asset = shift_radio("1142").asset
    key_asset = FakeAsset.new(type: Asset::TYPE_KEY, barcode: "22", shift_only: true, asset_group_id: nil)
    assert_equal "shift radio 1142", desk.asset_label(radio_asset)
    assert_equal "radio 1142", desk.asset_label(radio_asset, short: true)
    assert_equal "Radio 1142", desk.asset_label(radio_asset, capitalized: true, short: true)
    assert_equal "Key 22", desk.asset_label(key_asset, short: true)
    assert_equal "Keeps shift radio 1142 until the end of the shift.", desk.kept_asset_line(shift_radio("1142"))
    assert_equal "Keeps event radio 2201 until the end of the event.", desk.kept_asset_line(event_radio("2201"))
    assert_not desk.split?

    past_slot = shift_slot(id: 11, position: DIRT, begins: Time.zone.local(2026, 8, 30, 17, 15, 0))
    started_slot_desk = build_desk(slots: Scheduling::Query::StartingSlots.new(imminent: [past_slot]))
    assert_equal ["Started", "10 minutes ago"], started_slot_desk.shift_slot_timing

    now_slot = shift_slot(id: 12, position: DIRT, begins: Time.zone.local(2026, 8, 30, 17, 25, 0))
    now_desk = build_desk(slots: Scheduling::Query::StartingSlots.new(imminent: [now_slot]))
    assert_equal ["Starts", "Now"], now_desk.shift_slot_timing

    # Outside DST (December), America/Los_Angeles is PST (UTC-8) while Phoenix
    # is MST (UTC-7); slot_begins is already on Current.time's clock so timing
    # must not add a phantom 60-minute offset.
    travel_to Time.zone.local(2026, 12, 29, 14, 0, 0) do
      winter_slot = shift_slot(id: 13, position: DIRT, begins: Time.zone.local(2026, 12, 29, 14, 35, 0),
                               timezone: "America/Los_Angeles")
      winter_desk = build_desk(slots: Scheduling::Query::StartingSlots.new(imminent: [winter_slot]))
      assert_equal ["Starts", "In 35 minutes"], winter_desk.shift_slot_timing
    end

    prev = make_entry(id: 1, position: TECH, on_duty: 2.hours.ago, off_duty: 5.minutes.ago)
    split = make_entry(id: 2, position: DIRT, on_duty: 5.minutes.ago, off_duty: nil, previous_timesheet_id: prev.id)
    split_desk = build_desk(on_duty_entry: split, timesheets: [prev, split],
                            assets: [shift_radio("1142", id: 1), gear_asset("3001", shift_only: true)])
    assert split_desk.split?
    assert_equal ["1142"], split_desk.held_radio_barcodes
  end

  test "ask_radio opens after a non-Burn-Perimeter shift with no radio held or returned, and is not outstanding" do
    travel_to Time.zone.local(2026, 8, 31, 0, 12, 0)
    ended = ended_dirt(review_status: Timesheet::STATUS_VERIFIED)
    old_returned = returned_shift_radio("1100", checked_in: ended.on_duty - 1.hour)

    # Radio returned BEFORE the shift started does not suppress ask_radio.
    desk = build_desk(ended_entry: ended, timesheets: [ended], returned_assets: [old_returned])
    assert_task desk, :gear, :open, "Ask about a radio", :ask_radio
    assert_equal :gear, desk.stage.key
    assert_empty desk.outstanding

    # Returning a radio since the first entry of a split chain suppresses ask_radio.
    first = make_entry(id: 9, position: TECH, on_duty: Time.zone.local(2026, 8, 30, 15, 0, 0),
                       off_duty: Time.zone.local(2026, 8, 30, 18, 2, 0),
                       review_status: Timesheet::STATUS_VERIFIED)
    second = make_entry(id: 10, position: DIRT, on_duty: Time.zone.local(2026, 8, 30, 18, 2, 0),
                        off_duty: Time.zone.local(2026, 8, 31, 0, 12, 0),
                        review_status: Timesheet::STATUS_VERIFIED, previous_timesheet_id: first.id)
    mid_split_return = returned_shift_radio("1142", checked_in: Time.zone.local(2026, 8, 30, 17, 30, 0))
    split_desk = build_desk(ended_entry: second, timesheets: [first, second],
                            returned_assets: [mid_split_return])
    assert_task split_desk, :gear, :done, "Everything returned", :gear_out

    # Burn Perimeter ended shift never asks about a radio.
    burn_ended = make_entry(id: 12, position: BURN, on_duty: Time.zone.local(2026, 8, 30, 18, 2, 0),
                            off_duty: Time.zone.local(2026, 8, 31, 0, 12, 0),
                            review_status: Timesheet::STATUS_VERIFIED)
    burn_desk = build_desk(ended_entry: burn_ended, timesheets: [burn_ended])
    assert_task burn_desk, :gear, :done, "Everything returned", :gear_out

    # Saying no_radio clears ask_radio.
    no_radio_desk = build_desk(ended_entry: ended, timesheets: [ended], said: "no_radio")
    assert_task no_radio_desk, :gear, :done, "Everything returned", :gear_out

    # Holding an event radio suppresses ask_radio.
    event_desk = build_desk(ended_entry: ended, timesheets: [ended],
                            event_info: make_event_info(event_radio_count: 1),
                            assets: [event_radio("2201")])
    assert_task event_desk, :gear, :done, "Event radio 2201 out", :gear_out
  end

  test "unsigned radio agreement keeps gear open with Agreement not signed and next_other_task skips self" do
    unsigned = make_event_info(signed_radio_checkout_agreement: false)
    on_duty = make_entry(id: 1, position: DIRT, on_duty: 5.minutes.ago, off_duty: nil)

    only_gear = build_desk(on_duty_entry: on_duty, timesheets: [on_duty], event_info: unsigned)
    assert_task only_gear, :gear, :open, "Agreement not signed", :give
    assert_nil only_gear.next_other_task(:gear)

    with_mail = build_desk(on_duty_entry: on_duty, timesheets: [on_duty],
                           undelivered_count: 1, event_info: unsigned, task: :gear)
    assert_equal :messages, with_mail.next_other_task(:gear).key
  end

  test "warn_no_shift_started? is true only when off duty with an imminent slot, can start, not leaving, nothing ended" do
    assert build_desk(slots: imminent_dirt_slots).warn_no_shift_started?
    assert_not build_desk.warn_no_shift_started?
    assert_not build_desk(slots: imminent_dirt_slots, said: "leaving").warn_no_shift_started?
    assert_not build_desk(person: make_person(on_site: false), slots: imminent_dirt_slots).warn_no_shift_started?
    assert_not build_desk(person: make_person(workable: false), slots: imminent_dirt_slots).warn_no_shift_started?
    on_duty = make_entry(id: 1, position: DIRT, on_duty: 5.minutes.ago, off_duty: nil)
    assert_not build_desk(on_duty_entry: on_duty, timesheets: [on_duty], slots: imminent_dirt_slots).warn_no_shift_started?
    ended = ended_dirt(review_status: Timesheet::STATUS_VERIFIED)
    assert_not build_desk(ended_entry: ended, timesheets: [ended], slots: imminent_dirt_slots).warn_no_shift_started?
  end

  # --- Skipping & wrapping --------------------------------------------------

  test "from: :review with messages open puts review on stage, then wraps back to messages once clear" do
    with_review = build_desk(undelivered_count: 1, timesheets: [past_unverified],
                             slots: imminent_dirt_slots, from: :review)
    assert_equal :review, with_review.stage.key
    assert_equal :review, with_review.next_key

    on_duty = make_entry(id: 10, position: DIRT, on_duty: 5.minutes.ago, off_duty: nil)
    only_messages = build_desk(on_duty_entry: on_duty, timesheets: [on_duty],
                               undelivered_count: 1, assets: [shift_radio("1142")],
                               from: :review)
    assert_equal :messages, only_messages.stage.key
    assert_equal :messages, only_messages.next_key
  end

  # --- Boundaries: 60 minutes, 5h 30m, 10h, split chains, cancelled pogs ----

  test "both sides of 60 minutes since shift start" do
    at_59 = make_entry(id: 10, position: DIRT, on_duty: 59.minutes.ago, off_duty: nil)
    desk_59 = build_desk(on_duty_entry: at_59, timesheets: [at_59],
                         assets: [shift_radio("1142", checked_out: at_59.on_duty)])

    assert_equal ["On Duty: Dirt", "Since 16:26"], desk_59.duty
    assert_task desk_59, :shift, :done, "Dirt started at 16:26", :on_duty
    assert_task desk_59, :gear, :done, "Shift radio 1142 out", :gear_out
    assert_empty desk_59.assets_to_collect

    at_61 = make_entry(id: 10, position: DIRT, on_duty: 61.minutes.ago, off_duty: nil)
    desk_61 = build_desk(on_duty_entry: at_61, timesheets: [at_61],
                         assets: [shift_radio("1142", checked_out: at_61.on_duty)])

    assert_equal ["On Duty: Dirt", "Since 16:24 · 1 hour 1 min"], desk_61.duty
    assert_task desk_61, :shift, :open, "On Dirt, 1 hour 1 min", :on_duty
    assert_task desk_61, :gear, :open, "Collect shift radio 1142", :collect
    assert_equal 1, desk_61.assets_to_collect.size

    # A shift radio handed out 10 minutes ago is not immediately asked back.
    desk_61_fresh = build_desk(on_duty_entry: at_61, timesheets: [at_61],
                               assets: [shift_radio("1142", checked_out: 10.minutes.ago)])
    assert_empty desk_61_fresh.assets_to_collect
    assert_task desk_61_fresh, :gear, :done, "Shift radio 1142 out", :gear_out
  end

  test "both sides of 5h 30m and 10h pog thresholds, three split entries, and cancelled pogs" do
    travel_to Time.zone.local(2026, 8, 31, 0, 0, 0)

    under_one = make_entry(id: 1, position: DIRT, on_duty: (5.hours + 29.minutes).ago,
                           off_duty: Current.time, review_status: Timesheet::STATUS_VERIFIED)
    desk_under = build_desk(ended_entry: under_one, timesheets: [under_one])
    assert_equal 0, desk_under.pogs_due
    assert_task desk_under, :pogs, :none, "No pog: 5 hours 29 mins", :no_pog

    at_one = make_entry(id: 2, position: DIRT, on_duty: (5.hours + 30.minutes).ago,
                        off_duty: Current.time, review_status: Timesheet::STATUS_VERIFIED)
    desk_one = build_desk(ended_entry: at_one, timesheets: [at_one])
    assert_equal 1, desk_one.pogs_due
    assert_task desk_one, :pogs, :open, "Give 1 meal pog", :pog

    under_two = make_entry(id: 3, position: DIRT, on_duty: (9.hours + 59.minutes).ago,
                           off_duty: Current.time, review_status: Timesheet::STATUS_VERIFIED)
    desk_under_two = build_desk(ended_entry: under_two, timesheets: [under_two])
    assert_equal 1, desk_under_two.pogs_due
    assert_task desk_under_two, :pogs, :open, "Give 1 meal pog", :pog

    # Three entries joined by splits totaling 10 hours: 4h + 3h + 3h.
    e1 = make_entry(id: 10, position: DIRT, on_duty: 10.hours.ago, off_duty: 6.hours.ago,
                    review_status: Timesheet::STATUS_VERIFIED)
    e2 = make_entry(id: 11, position: TECH, on_duty: 6.hours.ago, off_duty: 3.hours.ago,
                    review_status: Timesheet::STATUS_VERIFIED, previous_timesheet_id: e1.id)
    e3 = make_entry(id: 12, position: DIRT, on_duty: 3.hours.ago, off_duty: Current.time,
                    review_status: Timesheet::STATUS_VERIFIED, previous_timesheet_id: e2.id)

    cancelled = FakePog.new(pog: PersonPog::POG_MEAL, status: PersonPog::STATUS_CANCELLED, timesheet_id: e3.id)
    shower = FakePog.new(pog: PersonPog::POG_SHOWER, status: PersonPog::STATUS_ISSUED, timesheet_id: e3.id)
    desk_two = build_desk(ended_entry: e3, timesheets: [e1, e2, e3], pogs: [cancelled, shower])

    assert_equal 10.hours.to_i, desk_two.shift_seconds
    assert_equal 2, desk_two.pogs_due
    assert_task desk_two, :pogs, :open, "Give 2 meal pogs", :pog

    # One half-meal pog on the first entry reduces remaining due to 1.
    given = FakePog.new(pog: PersonPog::POG_HALF_MEAL, status: PersonPog::STATUS_ISSUED, timesheet_id: e1.id)
    desk_one_left = build_desk(ended_entry: e3, timesheets: [e1, e2, e3], pogs: [cancelled, given])
    assert_equal 1, desk_one_left.pogs_due
    assert_task desk_one_left, :pogs, :open, "Give 1 meal pog", :pog
  end

  # --- Radio accounting scenarios -------------------------------------------

  test "specialized radio only needs no second radio and is collected only when leaving" do
    spec = event_radio("5501", group_id: 7)
    info = make_event_info(event_radio_count: 1, radio_groups: [FakeGroup.new(id: 7)])

    arriving = build_desk(event_info: info, assets: [spec])
    assert_nil arriving.radios_to_give
    assert_empty arriving.assets_to_collect
    assert_task arriving, :gear, :done, "Event radio 5501 out", :gear_out

    no_allowance = build_desk(event_info: make_event_info(radio_groups: [FakeGroup.new(id: 7)]), assets: [spec])
    assert_nil no_allowance.radios_to_give
    assert_empty no_allowance.assets_to_collect

    leaving = build_desk(event_info: info, assets: [spec], said: "leaving")
    assert_equal [spec], leaving.assets_to_collect
    assert_task leaving, :gear, :open, "Collect event radio 5501", :collect
  end

  test "event radio allowance of 2 with 0 or 1 held ignores optional shift radio grant" do
    info = make_event_info(event_radio_count: 2, shift_radio_count: 1)

    none_held = build_desk(event_info: info)
    assert_equal HqShiftDesk::RadiosToGive.new(count: 2, kind: :event), none_held.radios_to_give
    assert_task none_held, :gear, :open, "Give 2 event radios", :give

    one_held = build_desk(event_info: info, assets: [event_radio("2201")])
    assert_equal HqShiftDesk::RadiosToGive.new(count: 1, kind: :event), one_held.radios_to_give
    assert_task one_held, :gear, :open, "Give 1 event radio", :give
  end

  test "additional shift radio grant adds to shift radios to give" do
    info = make_event_info(shift_radio_count: 1)

    none_held = build_desk(event_info: info)
    assert_equal HqShiftDesk::RadiosToGive.new(count: 2, kind: :shift), none_held.radios_to_give
    assert_task none_held, :gear, :open, "Give 2 shift radios", :give

    on_duty = make_entry(id: 10, position: DIRT, on_duty: 5.minutes.ago, off_duty: nil)
    one_held = build_desk(on_duty_entry: on_duty, timesheets: [on_duty],
                          event_info: info, assets: [shift_radio("1142")])
    assert_equal HqShiftDesk::RadiosToGive.new(count: 1, kind: :shift), one_held.radios_to_give
    assert_task one_held, :gear, :open, "Give 1 shift radio", :give
  end

  test "event radios over the allowance collect the newest checked out" do
    older = event_radio("2201", id: 1, checked_out: 3.hours.ago)
    newer = event_radio("2202", id: 2, checked_out: 1.hour.ago)
    desk = build_desk(event_info: make_event_info(event_radio_count: 1), assets: [newer, older])

    assert_equal [newer], desk.assets_to_collect
    assert_nil desk.radios_to_give
    assert_task desk, :gear, :open, "Collect event radio 2202", :collect
  end

  test "off duty with no ended entry still collects an unreturned shift radio" do
    old_radio = shift_radio("1142", checked_out: 3.hours.ago)
    desk = build_desk(assets: [old_radio])

    assert_equal [old_radio], desk.assets_to_collect
    assert_nil desk.radios_to_give
    assert_task desk, :gear, :open, "Collect shift radio 1142", :collect

    # Even when authorized for event radios, collecting a shift radio comes before issuing.
    event_auth = build_desk(event_info: make_event_info(event_radio_count: 2), assets: [old_radio])
    assert_equal [old_radio], event_auth.assets_to_collect
    assert_nil event_auth.radios_to_give
    assert_task event_auth, :gear, :open, "Collect shift radio 1142", :collect

    # A shift radio checked out within the resignin window is not asked back before starting,
    # whereas an ended entry still collects a freshly checked-out shift radio.
    fresh_radio = shift_radio("1143", checked_out: 10.minutes.ago)
    fresh_desk = build_desk(assets: [fresh_radio])
    assert_empty fresh_desk.assets_to_collect
    assert_task fresh_desk, :gear, :done, "Shift radio 1143 out", :gear_out

    ended = make_entry(id: 10, position: DIRT, on_duty: 20.minutes.ago, off_duty: 2.minutes.ago,
                       review_status: Timesheet::STATUS_VERIFIED)
    ended_fresh = build_desk(ended_entry: ended, timesheets: [ended], assets: [fresh_radio])
    assert_equal [fresh_radio], ended_fresh.assets_to_collect
  end

  test "off duty at the event radio limit asks for nothing until leaving, and shift-only hands back an event radio" do
    tomorrow = shift_slot(id: 20, position: DIRT, begins: Time.zone.local(2026, 8, 31, 12, 0, 0))
    info = make_event_info(event_radio_count: 2)
    two_event = [event_radio("2201", id: 1), event_radio("2202", id: 2)]

    at_limit = build_desk(event_info: info, assets: two_event,
                          slots: Scheduling::Query::StartingSlots.new(upcoming: [tomorrow]))
    assert_nil at_limit.radios_to_give
    assert_empty at_limit.assets_to_collect
    assert_task at_limit, :gear, :done, "2 items out", :gear_out

    no_more_shifts = build_desk(event_info: info, assets: two_event)
    assert_nil no_more_shifts.radios_to_give
    assert_empty no_more_shifts.assets_to_collect
    assert_task no_more_shifts, :gear, :done, "2 items out", :gear_out

    leaving = build_desk(event_info: info, assets: two_event, said: "leaving")
    assert_equal two_event, leaving.assets_to_collect
    assert_task leaving, :gear, :open, "Collect 2 items", :collect

    # Shift-radio-only person holding an event radio hands it back immediately.
    event = event_radio("2201")
    shift_only = build_desk(assets: [event])
    assert_equal [event], shift_only.assets_to_collect
    assert_nil shift_only.radios_to_give
    assert_task shift_only, :gear, :open, "Collect event radio 2201", :collect
  end

  test "on duty past an hour with no radios or an event radio within limit asks for nothing until leaving" do
    on_duty = make_entry(id: 10, position: DIRT, on_duty: 2.hours.ago, off_duty: nil)

    nothing_out = build_desk(on_duty_entry: on_duty, timesheets: [on_duty],
                             event_info: make_event_info(event_radio_count: 1))
    assert_nil nothing_out.radios_to_give
    assert_empty nothing_out.assets_to_collect
    assert_task nothing_out, :gear, :none, "Nothing out", :gear_out

    event = event_radio("2201")
    kept_event = build_desk(on_duty_entry: on_duty, timesheets: [on_duty],
                            event_info: make_event_info(event_radio_count: 1),
                            assets: [event])
    assert_empty kept_event.assets_to_collect
    assert_task kept_event, :gear, :done, "Event radio 2201 out", :gear_out

    shift = shift_radio("1142", checked_out: 2.hours.ago)
    both = build_desk(on_duty_entry: on_duty, timesheets: [on_duty],
                      event_info: make_event_info(event_radio_count: 1),
                      assets: [shift, event])
    assert_equal [shift], both.assets_to_collect
    assert_task both, :gear, :open, "Collect shift radio 1142", :collect
  end

  # --- Stage routing, confirm bypass, start blocks, resumed, warnings -------

  test "from: :shift after just starting a shift falls back to :gear when nothing stops the panel" do
    on_duty = make_entry(id: 10, position: BURN, on_duty: 5.minutes.ago, off_duty: nil)
    desk = build_desk(on_duty_entry: on_duty, timesheets: [on_duty], from: :shift)

    assert_equal :gear, desk.stage.key
    assert_task desk, :gear, :none, "May not need a radio", :gear_out

    # Other from: values keep their own fallback.
    from_pogs = build_desk(on_duty_entry: on_duty, timesheets: [on_duty], from: :pogs)
    assert_equal :pogs, from_pogs.stage.key
  end

  test "form bypasses confirm panel while keeping shift task open as Confirm" do
    previous = make_entry(id: 10, position: TECH, on_duty: 3.hours.ago, off_duty: 5.minutes.ago,
                          review_status: Timesheet::STATUS_UNVERIFIED)
    on_duty = make_entry(id: 11, position: DIRT, on_duty: 5.minutes.ago, off_duty: nil,
                         previous_timesheet_id: previous.id)

    split_current = build_desk(on_duty_entry: on_duty, timesheets: [previous, on_duty], form: "current")
    assert_task split_current, :shift, :open, "Confirm Tech On Call", :on_duty

    split_form = build_desk(on_duty_entry: on_duty, timesheets: [previous, on_duty], form: "split")
    assert_task split_form, :shift, :open, "Confirm Tech On Call", :on_duty

    split_position = build_desk(on_duty_entry: on_duty, timesheets: [previous, on_duty], form: "position")
    assert_task split_position, :shift, :open, "Confirm Tech On Call", :confirm

    ended = make_entry(id: 12, position: DIRT, on_duty: 4.hours.ago, off_duty: 5.minutes.ago,
                       review_status: Timesheet::STATUS_UNVERIFIED)
    ended_pos = build_desk(ended_entry: ended, timesheets: [ended], form: "position")
    assert_task ended_pos, :shift, :open, "Confirm 3 hours 55 mins", :ended

    ended_split = build_desk(ended_entry: ended, timesheets: [ended], form: "split")
    assert_task ended_split, :shift, :open, "Confirm 3 hours 55 mins", :confirm

    ended_with_slot = build_desk(ended_entry: ended, timesheets: [ended],
                                 slots: imminent_dirt_slots, form: "current")
    assert_task ended_with_slot, :shift, :open, "Confirm 3 hours 55 mins", :start
  end

  test "off site with from advances through open tasks before site and leaves next_key nil" do
    off = make_person(on_site: false)

    with_mail = build_desk(person: off, undelivered_count: 1, timesheets: [past_unverified], from: :messages)
    assert_equal :messages, with_mail.stage.key
    assert_nil with_mail.next_key

    after_mail = build_desk(person: off, undelivered_count: 0, timesheets: [past_unverified], from: :messages)
    assert_equal :review, after_mail.stage.key
    assert_nil after_mail.next_key

    from_site = build_desk(person: off, undelivered_count: 1, timesheets: [past_unverified], from: :site)
    assert_equal :site, from_site.stage.key
    assert_nil from_site.next_key

    initial = build_desk(person: off, undelivered_count: 1)
    assert_equal :site, initial.stage.key
    assert_nil initial.next_key
  end

  test "a plain visit opens on unreviewed entries, then the shift, then the first open task" do
    on_duty = make_entry(id: 10, position: DIRT, on_duty: 2.hours.ago, off_duty: nil)
    ended = make_entry(id: 12, position: DIRT, on_duty: 4.hours.ago, off_duty: 5.minutes.ago,
                       review_status: Timesheet::STATUS_UNVERIFIED)
    opens_on = ->(**state) { build_desk(undelivered_count: 1, **state).stage.key }

    assert_equal :review, opens_on.(on_duty_entry: on_duty, timesheets: [past_unverified, on_duty])
    assert_equal :review, opens_on.(person: make_person(on_site: false), timesheets: [past_unverified])
    assert_equal :shift, opens_on.(on_duty_entry: on_duty, timesheets: [on_duty])
    assert_equal :shift, opens_on.(ended_entry: ended, timesheets: [ended])
    assert_equal :messages, opens_on.()
    assert_equal :messages, opens_on.(slots: imminent_dirt_slots)

    # An address that names a task, or the one just finished, keeps its own order.
    assert_equal :gear, opens_on.(on_duty_entry: on_duty, timesheets: [past_unverified, on_duty], task: :gear)
    assert_equal :messages, opens_on.(on_duty_entry: on_duty, timesheets: [past_unverified, on_duty], from: :site)
  end

  test "a plain visit opens on the radio while a shift has just started" do
    on_duty = make_entry(id: 10, position: DIRT, on_duty: 59.minutes.ago, off_duty: nil)
    older = make_entry(id: 11, position: DIRT, on_duty: 61.minutes.ago, off_duty: nil)
    opens_on = ->(**state) { build_desk(undelivered_count: 1, **state).stage }

    assert_equal [:gear, :give], opens_on.(on_duty_entry: on_duty, timesheets: [on_duty]).to_h.values_at(:key, :panel)
    assert_equal [:gear, :gear_out], opens_on.(on_duty_entry: on_duty, timesheets: [on_duty],
                                               assets: [shift_radio("1142")]).to_h.values_at(:key, :panel)
    assert_equal :shift, opens_on.(on_duty_entry: older, timesheets: [older]).key
    assert_equal :gear, opens_on.(on_duty_entry: older, timesheets: [older], said: "resumed").key
    assert_equal :review, opens_on.(on_duty_entry: on_duty, timesheets: [past_unverified, on_duty]).key

    # After a split, the first half is confirmed before the radio.
    first = make_entry(id: 9, position: TECH, on_duty: 3.hours.ago, off_duty: 5.minutes.ago)
    second = make_entry(id: 12, position: DIRT, on_duty: 5.minutes.ago, off_duty: nil, previous_timesheet_id: first.id)
    assert_equal :shift, opens_on.(on_duty_entry: second, timesheets: [first, second]).key
    first.review_status = Timesheet::STATUS_VERIFIED
    assert_equal :gear, opens_on.(on_duty_entry: second, timesheets: [first, second]).key
  end

  test "radios already out are known, and a specialized one stands in for the event radio" do
    group = FakeGroup.new(id: 7)
    info = make_event_info(event_radio_count: 2, radio_groups: [group])

    one = build_desk(event_info: info, assets: [event_radio("2201")])
    assert_not one.event_radios_out?
    assert_not one.specialized_radio_out?
    assert_not one.radio_group_out?(group)

    both = build_desk(event_info: info, assets: [event_radio("2201"), event_radio("2202", id: 2)])
    assert both.event_radios_out?

    specialized = build_desk(event_info: info, assets: [event_radio("2203", group_id: 7)])
    assert_not specialized.event_radios_out?
    assert specialized.specialized_radio_out?
    assert specialized.radio_group_out?(group)
  end

  test "excluded_slots excludes slots of earlier entries in timesheets such as first half of a split" do
    first_slot = shift_slot(id: 10, position: TECH, begins: Time.zone.local(2026, 8, 30, 17, 15, 0))
    first = make_entry(id: 1, position: TECH, on_duty: 20.minutes.ago, off_duty: 5.minutes.ago,
                       review_status: Timesheet::STATUS_VERIFIED, slot_id: 10)
    second = make_entry(id: 2, position: DIRT, on_duty: 5.minutes.ago, off_duty: nil,
                        previous_timesheet_id: first.id, slot_id: nil)

    desk = build_desk(on_duty_entry: second, timesheets: [first, second],
                      slots: Scheduling::Query::StartingSlots.new(imminent: [first_slot]))
    assert_nil desk.shift_slot
    assert_not desk.more_sign_ups?
  end

  test "said resumed treats an older on-duty shift as just started and does nothing off duty" do
    on_duty = make_entry(id: 10, position: DIRT, on_duty: 3.hours.ago, off_duty: nil)
    resumed = build_desk(on_duty_entry: on_duty, timesheets: [on_duty], from: :shift, said: "resumed")

    assert resumed.just_started_shift?
    assert_not resumed.split?
    assert_task resumed, :shift, :done, "Dirt started at 14:25", :on_duty
    assert_equal :gear, resumed.stage.key

    previous = make_entry(id: 9, position: TECH, on_duty: 5.hours.ago, off_duty: 3.hours.ago,
                          review_status: Timesheet::STATUS_UNVERIFIED)
    split_old = make_entry(id: 10, position: DIRT, on_duty: 3.hours.ago, off_duty: nil,
                           previous_timesheet_id: previous.id)
    resumed_split = build_desk(on_duty_entry: split_old, timesheets: [previous, split_old], said: "resumed")
    assert resumed_split.split?
    assert_equal previous, resumed_split.entry_to_confirm

    off_duty_resumed = build_desk(said: "resumed")
    assert_not off_duty_resumed.just_started_shift?
  end

  test "start_block handles hat_rack and no_positions and leaving suppresses radios_to_give" do
    hat = build_desk(slots: imminent_dirt_slots, start_block: :hat_rack)
    assert_not hat.may_start?
    assert_task hat, :shift, :none, "May not check in", :not_allowed
    assert_nil hat.radios_to_give

    no_pos = build_desk(start_block: :no_positions)
    assert_not no_pos.may_start?
    assert_task no_pos, :shift, :none, "No positions to check in to", :start_pick
    assert_nil no_pos.radios_to_give

    on_duty = make_entry(id: 10, position: DIRT, on_duty: 5.minutes.ago, off_duty: nil)
    leaving_on_duty = build_desk(on_duty_entry: on_duty, timesheets: [on_duty], said: "leaving")
    assert_nil leaving_on_duty.radios_to_give
  end

  test "entry_to_confirm for an ended shift comes from timesheets so check_times warnings are preserved" do
    bare_ended = make_entry(id: 10, position: DIRT, on_duty: 12.hours.ago, off_duty: 5.minutes.ago,
                            review_status: Timesheet::STATUS_UNVERIFIED)
    checked_ended = make_entry(id: 10, position: DIRT, on_duty: 12.hours.ago, off_duty: 5.minutes.ago,
                               review_status: Timesheet::STATUS_UNVERIFIED)
    desk = build_desk(ended_entry: bare_ended, timesheets: [checked_ended])

    assert_same checked_ended, desk.entry_to_confirm

    fallback_desk = build_desk(ended_entry: bare_ended, timesheets: [])
    assert_same bare_ended, fallback_desk.entry_to_confirm
  end

  # --- Untrusted input ------------------------------------------------------

  test "untrusted task, from, and said values are safely ignored" do
    [
      { task: "unknown", from: "nope", said: "bogus" },
      { task: :unknown, from: :nope, said: :leaving },
      { task: ["review"], from: ["gear"], said: ["leaving"] },
      { task: { a: 1 }, from: { b: 2 }, said: { c: 3 } }
    ].each do |bad_params|
      desk = build_desk(undelivered_count: 1, **bad_params)

      assert_equal :messages, desk.stage.key, "for #{bad_params.inspect}"
      assert_task desk, :shift, :open, "Ask which position", :start_pick
      assert_task desk, :site, :later, "No more sign-ups", :site_later
    end
  end

  # --- Real records loaded as the controller loads them ---------------------

  test "saved records loaded as HQ loads them run zero queries across every reader" do
    travel_to Time.zone.local(2026, 8, 30, 21, 40, 0)
    subject = person(:ranger_with_custom_gender)
    viewer = person(:active_ranger)
    subject.update_columns(on_site: true)

    Position.find_or_create_by!(id: Position::TRAINING) do |position|
      position.title = "In-Person Training"
      position.type = Position::TYPE_TRAINING
      position.active = true
    end
    first_pos = Position.create!(title: "Tech On Call", active: true, no_training_required: true)
    second_pos = Position.create!(title: "Dirt Patrol", active: true, no_training_required: true)

    # State 1: on duty after a split with an unverified previous entry and a shift radio out.
    previous = Timesheet.new(person_id: subject.id, position_id: first_pos.id,
                             on_duty: Time.zone.local(2026, 8, 30, 18, 2, 0),
                             off_duty: Time.zone.local(2026, 8, 30, 21, 40, 0),
                             review_status: Timesheet::STATUS_UNVERIFIED)
    previous.save!(validate: false)
    on_duty = Timesheet.new(person_id: subject.id, position_id: second_pos.id,
                            on_duty: Time.zone.local(2026, 8, 30, 21, 40, 0),
                            off_duty: nil, previous_timesheet_id: previous.id,
                            review_status: Timesheet::STATUS_UNVERIFIED)
    on_duty.save!(validate: false)
    previous.update_column(:next_timesheet_id, on_duty.id)

    radio = Asset.create!(barcode: "1142", type: Asset::TYPE_RADIO, year: Current.year, shift_only: true)
    person_asset = PersonAsset.create!(person_id: subject.id, asset_id: radio.id, checked_out: 3.hours.ago)

    loaded = load_hq_records(subject)
    split_desk = nil
    assert_no_queries do
      split_desk = HqShiftDesk.new(**loaded)
      read_all_public_readers(split_desk)
    end

    assert_scene split_desk,
                 stage: :shift, next_key: :shift,
                 duty: ["On Duty: Dirt Patrol", "Since 21:40"],
                 tasks: {
                   messages: [:done, "None to deliver", :messages_none],
                   review: [:done, "All reviewed", :review_none],
                   shift: [:open, "Confirm Tech On Call", :confirm],
                   gear: [:none, "#{subject.callsign} keeps radio 1142", :gear_out],
                   pogs: [:later, "At the end of the shift", :pogs_later],
                   site: [:later, "No more sign-ups", :site_later]
                 }

    # State 2: just ended with the radio returned and a meal pog recorded.
    travel_to Time.zone.local(2026, 8, 31, 0, 12, 0)
    previous.update_column(:review_status, Timesheet::STATUS_VERIFIED)
    on_duty.update_columns(off_duty: Current.time, review_status: Timesheet::STATUS_VERIFIED)
    person_asset.update!(checked_in: Current.time)
    PersonPog.create!(person_id: subject.id, issued_by_id: viewer.id,
                      pog: PersonPog::POG_MEAL, timesheet_id: on_duty.id)

    loaded_ended = load_hq_records(subject)
    ended_desk = nil
    assert_no_queries do
      ended_desk = HqShiftDesk.new(**loaded_ended)
      read_all_public_readers(ended_desk)
    end

    assert_scene ended_desk,
                 stage: :site, next_key: :site,
                 duty: ["Off Duty", "Dirt Patrol ended at 00:12 · 2 hours 32 mins"],
                 tasks: {
                   messages: [:done, "None to deliver", :messages_none],
                   review: [:done, "All reviewed", :review_none],
                   shift: [:done, "Dirt Patrol, 2 hours 32 mins", :ended],
                   gear: [:done, "Everything returned", :gear_out],
                   pogs: [:done, "1 meal pog given", :pog],
                   site: [:open, "Ask if done for the year", :ask_done]
                 }
  end

  private

  def load_hq_records(subject)
    on_duty_entry = Timesheet.find_person_on_duty(subject.id)
    ended_entry = on_duty_entry ? nil : ShiftManage.recently_signed_off_entry(subject)
    assets, returned_assets = PersonAsset.find_for_query(person_id: subject.id, year: Current.year)
                                         .partition { |row| row.checked_in.nil? }
    {
      person: subject,
      on_duty_entry:,
      ended_entry:,
      timesheets: Timesheet.find_for_query(person_id: subject.id, year: Current.year, check_times: true),
      slots: Scheduling::Query.retrieve_starting_slots_for_person(subject.id),
      undelivered_count: 0,
      event_info: PersonEventInfo.find_for_person_year(subject, Current.year),
      has_meal_pass: false,
      assets:,
      returned_assets:,
      pogs: PersonPog.find_for_query(person_id: subject.id, year: Current.year).to_a
    }
  end

  def read_all_public_readers(desk)
    [
      desk.tasks, desk.stage, desk.next_key, desk.duty,
      desk.entries_to_review, desk.entry_to_confirm, desk.shift_slot, desk.imminent_slots,
      desk.radios_to_give, desk.assets_to_collect, desk.assets_kept, desk.pogs_due,
      desk.given_meal_pogs, desk.total_meal_pogs_owed, desk.ended_shift_chain,
      desk.shift_seconds, desk.outstanding, desk.more_sign_ups?,
      desk.remaining_sign_up_count, desk.next_sign_up_summary,
      desk.split?, desk.just_started_shift?,
      desk.leaving?, desk.may_start?, desk.warn_no_shift_started?, desk.own_meals, desk.burn_perimeter?,
      desk.said_param, desk.next_task,
      desk.held_radio_barcodes, desk.shift_slot_clock_time, desk.shift_slot_timing,
      desk.event_radios_out?, desk.specialized_radio_out?
    ]
  end

  def make_person(callsign: "Dusty", on_site: true, applicant: false, workable: true)
    FakePerson.new(callsign:, on_site:, applicant:, workable:)
  end

  def make_event_info(event_radio_count: 0, shift_radio_count: 0, radio_groups: [],
                      signed_radio_checkout_agreement: true)
    FakeEventInfo.new(event_radio_count:, shift_radio_count:, radio_groups:,
                      signed_radio_checkout_agreement:)
  end

  def make_entry(id:, position:, on_duty:, off_duty:, review_status: Timesheet::STATUS_UNVERIFIED,
                 slot_id: nil, previous_timesheet_id: nil)
    FakeEntry.new(id:, position_id: position.id, position:, on_duty:, off_duty:,
                  review_status:, slot_id:, previous_timesheet_id:)
  end

  def past_unverified
    make_entry(id: 1, position: DIRT,
               on_duty: Time.zone.local(2026, 8, 28, 10, 0, 0),
               off_duty: Time.zone.local(2026, 8, 28, 16, 5, 0),
               review_status: Timesheet::STATUS_UNVERIFIED)
  end

  def ended_dirt(review_status:)
    make_entry(id: 10, position: DIRT,
               on_duty: Time.zone.local(2026, 8, 30, 18, 2, 0),
               off_duty: Time.zone.local(2026, 8, 31, 0, 12, 0),
               review_status:)
  end

  def shift_slot(id:, position:, begins:, timezone: "America/Phoenix")
    Scheduling::Summaries::ShiftInfo.new(
      slot_id: id, slot_description: "Swing", position_id: position.id,
      position_title: position.title, slot_begins: begins,
      slot_ends: begins + 6.hours, slot_timezone: timezone
    )
  end

  def imminent_dirt_slots
    slot = shift_slot(id: 10, position: DIRT, begins: Time.zone.local(2026, 8, 30, 18, 0, 0))
    Scheduling::Query::StartingSlots.new(imminent: [slot])
  end

  def shift_radio(barcode, id: 1, checked_out: 10.minutes.ago)
    FakePersonAsset.new(id:, asset: FakeAsset.new(type: Asset::TYPE_RADIO, barcode:, shift_only: true,
                                                  asset_group_id: nil),
                        checked_out:, checked_in: nil)
  end

  def returned_shift_radio(barcode, id: 1, checked_out: 6.hours.ago, checked_in: Current.time)
    FakePersonAsset.new(id:, asset: FakeAsset.new(type: Asset::TYPE_RADIO, barcode:, shift_only: true,
                                                  asset_group_id: nil),
                        checked_out:, checked_in:)
  end

  def event_radio(barcode, id: 1, group_id: nil, checked_out: 1.day.ago)
    FakePersonAsset.new(id:, asset: FakeAsset.new(type: Asset::TYPE_RADIO, barcode:, shift_only: false,
                                                  asset_group_id: group_id),
                        checked_out:, checked_in: nil)
  end

  def gear_asset(barcode, shift_only:, id: 9, checked_out: 1.hour.ago)
    FakePersonAsset.new(id:, asset: FakeAsset.new(type: Asset::TYPE_GEAR, barcode:, shift_only:,
                                                  asset_group_id: nil),
                        checked_out:, checked_in: nil)
  end

  def build_desk(**overrides)
    defaults = {
      person: make_person,
      on_duty_entry: nil,
      ended_entry: nil,
      timesheets: [],
      slots: Scheduling::Query::StartingSlots.new,
      undelivered_count: 0,
      event_info: make_event_info,
      has_meal_pass: false,
      assets: [],
      returned_assets: [],
      pogs: [],
      task: nil,
      from: nil,
      said: nil
    }
    HqShiftDesk.new(**defaults.merge(overrides))
  end

  def assert_task(desk, key, state, status, panel = nil)
    task = desk.tasks.find { |item| item.key == key }
    assert_not_nil task, "expected task #{key}"
    assert_equal state, task.state, "#{key} state"
    assert_equal status, task.status, "#{key} status"
    assert_equal panel, task.panel, "#{key} panel" if panel
  end

  def assert_scene(desk, stage:, next_key:, duty:, tasks:)
    assert_equal stage, desk.stage.key, "stage"
    if next_key.nil?
      assert_nil desk.next_key, "next_key"
    else
      assert_equal next_key, desk.next_key, "next_key"
    end
    assert_equal duty, desk.duty, "duty"
    tasks.each do |key, (state, status, panel)|
      assert_task desk, key, state, status, panel
    end
  end
end
