# frozen_string_literal: true

require "test_helper"

class Hq::ShiftManageControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include ActiveSupport::Testing::TimeHelpers
  include TimesheetAdminTestHelper
  include DomIdTestHelper

  setup do
    travel_to Time.zone.local(2026, 8, 30, 12, 0, 0)
    Rails.cache.clear
    Current.reset

    @viewer = person(:active_ranger)
    @subject = person(:ranger_with_custom_gender)

    ensure_role(Role::SHIFT_MANAGEMENT, "Shift Management")
    grant_role(@viewer, Role::SHIFT_MANAGEMENT)

    # The HQ shell loads PersonEventInfo, whose training lookup falls back to
    # Position.find(Position::TRAINING) — the fixtures do not pin that id.
    Position.find_or_create_by!(id: Position::TRAINING) do |position|
      position.title = "In-Person Training"
      position.type = Position::TYPE_TRAINING
      position.active = true
    end

    @subject.update_columns(on_site: true)
    PersonPosition.find_or_create_by!(person_id: @subject.id, position_id: positions(:khaki_supervisor).id)

    sign_in_as(@viewer)
  end

  teardown do
    Current.reset
    travel_back
    Rails.cache.clear
  end

  # --- Access gate ----------------------------------------------------------

  test "redirects away when the HQ Window Interface setting is off" do
    Setting.find_or_create_by(name: Setting::HQ_WINDOW_INTERFACE_ENABLED).update!(value: "false")

    get hq_shift_manage_path(@subject)

    assert_redirected_to person_path(@subject)
    assert_equal "The HQ Window Interface is not currently available.", flash[:error]
  end

  test "requires the admin or shift management permission" do
    sign_in_as(@subject)

    get hq_shift_manage_path(@viewer)

    assert_redirected_to me_root_path
  end

  # --- Task Rail structure & DOM IDs ----------------------------------------

  test "renders the six Task Rail lines with one aria-current, data-active-ignore, and unique DOM IDs" do
    get hq_shift_manage_path(@subject)

    assert_response :success
    assert_unique_dom_ids
    assert_select "nav[aria-label='Tasks'][data-active-ignore]"
    assert_select "nav[aria-label='Tasks'] a[data-turbo-action='replace']", count: 6
    assert_select "nav[aria-label='Tasks'] a[aria-current='true']", count: 1
    assert_select "nav[aria-label='Tasks'] a[data-task='shift'][aria-current='true']"
    assert_select "nav[aria-label='Tasks'] a[data-task='site'][href*='said=leaving']"
    assert_select "#hq-stage .btn-primary", count: 1
  end

  test "Site Check-Out link omits said=leaving when site panel is ask_done or off_site" do
    create_timesheet!(review_status: Timesheet::STATUS_VERIFIED,
                      on_duty: 4.hours.ago, off_duty: 10.minutes.ago)

    get hq_shift_manage_path(@subject)
    assert_response :success
    assert_select "nav[aria-label='Tasks'] a[data-task='site'][href*='said=leaving']", count: 0

    @subject.update_columns(on_site: false)
    get hq_shift_manage_path(@subject)
    assert_response :success
    assert_select "nav[aria-label='Tasks'] a[data-task='site'][href*='said=leaving']", count: 0
  end

  # --- Messages panel & deliver_message -------------------------------------

  # An applicant has no mailbox at the window (MessagesConcern#refuse_applicant).
  test "undelivered mail puts Messages on stage, clears on delivery or read, and skips applicants" do
    first = PersonMessage.create!(message_type: PersonMessage::MESSAGE_TYPE_CONTACT, person_id: @subject.id,
                                  creator_person_id: @viewer.id, sender_person_id: @viewer.id,
                                  sender_type: PersonMessage::SENDER_TYPE_PERSON, subject: "Hello", body: "First body")

    get hq_shift_manage_path(@subject)
    assert_response :success
    assert_unique_dom_ids
    assert_select "nav a[data-task='messages'][aria-current='true']", text: /1 to deliver/
    assert_select "#hq-stage", text: /You have a message from #{Regexp.escape(@viewer.callsign)}\./
    assert_select "#hq-stage", text: /First body/
    assert_select "#hq-stage .btn-primary", count: 1, text: "Mark As Delivered"
    assert_select "#hq-stage a[href='#{hq_message_path(@subject, first)}']", text: "Open in Messages"

    second = PersonMessage.create!(message_type: PersonMessage::MESSAGE_TYPE_CONTACT, person_id: @subject.id,
                                   creator_person_id: @viewer.id, sender_person_id: @viewer.id,
                                   sender_type: PersonMessage::SENDER_TYPE_PERSON, subject: "Second", body: "Second body")

    get hq_shift_manage_path(@subject)
    assert_response :success
    assert_select "nav a[data-task='messages']", text: /2 to deliver/
    assert_select "#hq-stage", text: /Message 1 of 2/
    assert_select "#hq-stage", text: /First body/

    # Delivered by HQ (still unread) + read by the Ranger (never delivered): both clear the prompt.
    first.mark_thread_delivered!(@subject.id, by: @viewer)
    second.mark_thread_read!(@subject.id)
    assert_not first.reload.thread_read?(@subject.id)
    assert_not second.reload.thread_delivered?(@subject.id)

    get hq_shift_manage_path(@subject, task: :messages)
    assert_response :success
    assert_select "nav a[data-task='messages']", text: /None to deliver/
    assert_select "#hq-stage", text: /Nothing to deliver\./
    assert_select "#hq-stage .btn-primary", count: 1

    # An applicant with an undelivered message gets "No mailbox here" and no Messages task on stage.
    PersonMessage.create!(message_type: PersonMessage::MESSAGE_TYPE_CONTACT, person_id: @subject.id,
                          creator_person_id: @viewer.id, sender_person_id: @viewer.id,
                          sender_type: PersonMessage::SENDER_TYPE_PERSON, subject: "Third", body: "Third body")
    @subject.update_columns(status: Person::ALPHA)

    get hq_shift_manage_path(@subject)
    assert_response :success
    assert_select "nav a[data-task='messages']", text: /No mailbox here/
    assert_select "nav a[data-task='messages'][aria-current='true']", count: 0

    get hq_shift_manage_path(@subject, task: :messages)
    assert_response :success
    assert_select "#hq-stage", text: /Applicants are not allowed to send or receive messages\./
    assert_select "#hq-stage .btn-primary", count: 1
  end

  test "deliver_message marks delivered by viewer without touching read state, refuses other people and applicants" do
    message = PersonMessage.create!(message_type: PersonMessage::MESSAGE_TYPE_CONTACT, person_id: @subject.id,
                                    creator_person_id: @viewer.id, sender_person_id: @viewer.id,
                                    sender_type: PersonMessage::SENDER_TYPE_PERSON, subject: "Radio", body: "Found it")

    post hq_shift_manage_deliver_message_path(@subject, message),
         params: { shown_through: message.id }

    assert_redirected_to hq_shift_manage_path(@subject, from: "messages")
    message.reload
    assert message.thread_delivered?(@subject.id)
    assert_equal @viewer.id, message.member(@subject.id).delivered_by_person_id
    assert_not message.thread_read?(@subject.id)

    # Success flash lands in the stage header (data-hq-shift-target=done, no role=status) and not as a toast.
    follow_redirect!
    assert_select "#hq-stage [data-hq-shift-target='done']", text: /Message marked as delivered\./
    assert_select "#hq-stage [role='status']", count: 0

    # Another person's message is refused.
    other = PersonMessage.create!(message_type: PersonMessage::MESSAGE_TYPE_CONTACT, person_id: @viewer.id,
                                  creator_person_id: @viewer.id, sender_person_id: @viewer.id,
                                  sender_type: PersonMessage::SENDER_TYPE_PERSON, subject: "Other", body: "Nope")
    post hq_shift_manage_deliver_message_path(@subject, other),
         params: { shown_through: other.id }

    assert_redirected_to hq_shift_manage_path(@subject, from: "messages")
    assert_equal "Invalid message id.", flash[:error]
    assert_not other.reload.thread_delivered?(@viewer.id)

    # An applicant is refused with 403.
    third = PersonMessage.create!(message_type: PersonMessage::MESSAGE_TYPE_CONTACT, person_id: @subject.id,
                                  creator_person_id: @viewer.id, sender_person_id: @viewer.id,
                                  sender_type: PersonMessage::SENDER_TYPE_PERSON, subject: "Blocked", body: "Body")
    @subject.update_columns(status: Person::ALPHA)

    post hq_shift_manage_deliver_message_path(@subject, third),
         params: { shown_through: third.id }

    assert_response :forbidden
    assert_not third.reload.thread_delivered?(@subject.id)
  end

  # --- Review panel & verification ------------------------------------------

  test "renders the review panel for an unverified past entry and does not block starting a shift" do
    entry = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED)
    position = Position.create!(title: "HQ Dirt", active: true, no_training_required: true)
    PersonPosition.create!(person_id: @subject.id, position_id: position.id)

    get hq_shift_manage_path(@subject)

    assert_response :success
    assert_unique_dom_ids
    assert_select "nav a[data-task='review'][aria-current='true']", text: /1 entry to review/
    assert_select "#hq-stage", text: /Is this past shift right\?/
    assert_select "#hq-stage .btn-primary", count: 1, text: "Yes, Mark Correct"
    assert_select "#hq-stage a[href=?]", hq_shift_manage_correction_form_path(@subject, entry.id), text: "No, Fix Entry"
    assert_select "#hq-stage a[href=?]", hq_shift_manage_new_missing_request_path(@subject)
    assert_select "#hq-stage a[href=?]", person_timesheets_path(@subject)

    # Unreviewed entries never block Shift (Decision 1).
    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "#hq-stage .btn-primary", count: 1
    assert_select "#hq-stage input[type='submit'][value='Start Shift']"
    assert_select "#hq-stage [hidden] input[value='Start Shift']", count: 0
    assert_equal Timesheet::STATUS_UNVERIFIED, entry.reload.review_status
  end

  test "review_none panel shows links and one primary button" do
    get hq_shift_manage_path(@subject, task: :review)

    assert_response :success
    assert_select "#hq-stage", text: /Every past entry is reviewed\./
    assert_select "#hq-stage a[href=?]", hq_shift_manage_new_missing_request_path(@subject)
    assert_select "#hq-stage a[href=?]", person_timesheets_path(@subject)
    assert_select "#hq-stage .btn-primary", count: 1
  end

  test "verify marks the entry verified, writes the audit row, and redirects with from=review or from=gear" do
    old_entry = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED)

    assert_difference -> { TimesheetLog.where(timesheet_id: old_entry.id, action: TimesheetLog::VERIFY).count } do
      patch hq_shift_manage_verify_timesheet_path(@subject, old_entry.id)
    end

    assert_redirected_to hq_shift_manage_path(@subject, from: "review")
    assert_equal "Timesheet entry verified.", flash[:success]
    assert_equal Timesheet::STATUS_VERIFIED, old_entry.reload.review_status

    ended = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED,
                              on_duty: 4.hours.ago, off_duty: 5.minutes.ago)
    patch hq_shift_manage_verify_timesheet_path(@subject, ended.id)

    assert_redirected_to hq_shift_manage_path(@subject, from: "gear")
    assert_equal "Timesheet entry verified.", flash[:success]
    assert_equal Timesheet::STATUS_VERIFIED, ended.reload.review_status
  end

  test "last year's timesheet entries and pogs are not found" do
    old_entry = create_timesheet!(review_status: Timesheet::STATUS_APPROVED,
                                  on_duty: Time.zone.local(2025, 8, 28, 10), off_duty: Time.zone.local(2025, 8, 28, 16))
    old_pog = PersonPog.create!(person_id: @subject.id, issued_by_id: @viewer.id, pog: PersonPog::POG_MEAL,
                                created_at: Time.zone.local(2025, 8, 28, 12))

    patch hq_shift_manage_unverify_timesheet_path(@subject, old_entry.id)

    assert_equal "That timesheet entry no longer exists. Reload the page and try again.", flash[:error]
    assert_equal Timesheet::STATUS_APPROVED, old_entry.reload.review_status

    patch hq_shift_manage_update_pog_path(@subject, old_pog.id),
          params: { pog_op: "cancel", person_pog: { notes: "Old" } }

    assert_equal "That pog record no longer exists. Reload the page and try again.", flash[:error]
    assert_equal PersonPog::STATUS_ISSUED, old_pog.reload.status
  end

  test "redirecting actions skip the HQ shell, which index loads" do
    entry = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED)

    patch hq_shift_manage_verify_timesheet_path(@subject, entry.id)

    assert_redirected_to hq_shift_manage_path(@subject, from: "review")
    assert_nil session[:hq_warned_person_id]

    get hq_shift_manage_path(@subject)

    assert_equal @subject.id, session[:hq_warned_person_id]
  end

  test "back-to-back shifts land on Radios & Gear and Meals & Showers before Start Shift" do
    Bmid.where(person_id: @subject.id).delete_all
    Provision.where(person_id: @subject.id).delete_all
    dirt = Position.create!(title: "HQ Dirt", active: true, no_training_required: true)
    PersonPosition.create!(person_id: @subject.id, position_id: dirt.id)
    slot = Slot.create!(position_id: dirt.id, begins: 30.minutes.from_now,
                        ends: 6.hours.from_now, description: "Swing",
                        timezone: "America/Phoenix", max: 10, active: true)
    PersonSlot.create!(person_id: @subject.id, slot_id: slot.id)
    ended = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED,
                              on_duty: 6.hours.ago - 10.minutes, off_duty: 5.minutes.ago)
    radio = Asset.create!(barcode: "1142", type: Asset::TYPE_RADIO, year: Current.year, shift_only: true)
    pa = PersonAsset.create!(person_id: @subject.id, asset_id: radio.id, checked_out: ended.on_duty)

    patch hq_shift_manage_verify_timesheet_path(@subject, ended.id)
    assert_redirected_to hq_shift_manage_path(@subject, from: "gear")

    follow_redirect!
    assert_select "nav a[data-task='gear'][aria-current='true']"

    patch hq_shift_manage_asset_check_in_path(@subject, pa.id)
    assert_redirected_to hq_shift_manage_path(@subject, from: "gear")

    follow_redirect!
    assert_select "nav a[data-task='pogs'][aria-current='true']", text: /Give 1 meal pog/
  end

  test "unverify marks the entry unverified, writes the audit row, and redirects with from=shift for ended entry" do
    ended = create_timesheet!(review_status: Timesheet::STATUS_VERIFIED,
                              on_duty: 4.hours.ago, off_duty: 5.minutes.ago)

    assert_difference -> { TimesheetLog.where(timesheet_id: ended.id, action: TimesheetLog::UNVERIFIED).count } do
      patch hq_shift_manage_unverify_timesheet_path(@subject, ended.id)
    end

    assert_redirected_to hq_shift_manage_path(@subject, from: "shift")
    assert_equal "Timesheet entry un-verified.", flash[:success]
    assert_equal Timesheet::STATUS_UNVERIFIED, ended.reload.review_status
  end

  test "an entry still on duty cannot be verified" do
    entry = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED, off_duty: nil)

    patch hq_shift_manage_verify_timesheet_path(@subject, entry.id)

    assert_redirected_to hq_shift_manage_path(@subject, from: "review")
    assert_equal Timesheet::STATUS_UNVERIFIED, entry.reload.review_status
  end

  # --- Corrections (modal + inline started/position_wrong) ------------------

  test "submitting a modal correction sets pending and redirects with from=review" do
    entry = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED)
    desired = positions(:ood_position)

    patch hq_shift_manage_submit_correction_path(@subject, entry.id),
          params: { timesheet: { desired_position_id: desired.id,
                                 desired_off_duty: "2026-08-28 17:00:00",
                                 additional_notes: "Stayed the extra hour handling traffic." } }

    assert_redirected_to hq_shift_manage_path(@subject, from: "review")
    entry.reload
    assert_equal Timesheet::STATUS_PENDING, entry.review_status
    assert_equal desired.id, entry.desired_position_id
  end

  test "the correction form renders as a modal turbo stream" do
    entry = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED)

    get hq_shift_manage_correction_form_path(@subject, entry.id)

    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_match 'turbo-stream action="update" target="modal"', response.body
    assert_match "hq-correction-modal", response.body
  end

  test "the confirm panel answers its question with Yes or No, and No opens the three corrections" do
    entry = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED,
                              on_duty: 4.hours.ago, off_duty: 5.minutes.ago)
    question_path = hq_shift_manage_path(@subject, task: :shift, said: "leaving")
    correction_path = hq_shift_manage_path(@subject, task: :shift, form: "correction", said: "leaving")
    corrections = ["Started Earlier", "Wrong Position", "Something Else"]

    get question_path
    assert_response :success
    assert_select "#hq-stage", text: /Is that right\?/
    assert_select "#hq-stage .btn-primary", count: 1, text: "Yes, Mark Correct"
    assert_select "#hq-stage a[href=?]", correction_path, text: "No, Fix Entry"
    corrections.each { |label| assert_select "#hq-stage a", text: label, count: 0 }
    # The answers come before the buttons that start a shift, for the Tab key and a screen reader.
    assert_select "#hq-stage h3", text: "Back on Shift"
    assert_equal ["Yes, Mark Correct", "No, Fix Entry", "Skip", "Resume Shift", "Start Another Shift"],
                 css_select("#hq-stage .btn").map { |button| button.text.strip }

    get correction_path
    assert_response :success
    assert_select "#hq-stage", text: /What needs to be corrected\?/
    assert_equal %w[Position Time Length], css_select("#hq-stage dt").map { |term| term.text.strip }
    assert_equal [*corrections, "Cancel"], css_select("#hq-stage .btn").map { |button| button.text.strip }
    assert_select "#hq-stage a[href=?]", hq_shift_manage_correction_form_path(@subject, entry.id), text: "Something Else"
    assert_select "#hq-stage a[href=?]", question_path, text: "Cancel"

    %w[started position_wrong].each do |form|
      get hq_shift_manage_path(@subject, task: :shift, form:, said: "leaving")
      assert_response :success
      assert_select "#hq-stage a[href=?]", correction_path, text: "Cancel"
    end

    # A shift that looks too long says so on both steps.
    slot = Slot.create!(position_id: entry.position_id, begins: 20.hours.ago, ends: 14.hours.ago, active: true)
    entry.update_columns(on_duty: 20.hours.ago, slot_id: slot.id)
    [question_path, correction_path].each do |path|
      get path
      assert_select "#hq-stage .badge", text: /Entry might be too long/
    end
  end

  test "Started Earlier inline form handles midnight rollover and enforces note validation at 422" do
    travel_to Time.zone.local(2026, 8, 31, 0, 15, 0)
    entry = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED,
                              on_duty: Time.zone.local(2026, 8, 30, 18, 2, 0),
                              off_duty: Time.zone.local(2026, 8, 31, 0, 12, 0))

    get hq_shift_manage_path(@subject, task: :shift, form: "started")
    assert_response :success
    assert_select "#hq-stage", text: /What time did you start\?/
    assert_select "#hq-stage dt", text: "Time"
    assert_select "#hq-stage", text: /Time Now/, count: 0
    assert_select "#hq-stage .btn-primary", count: 1
    assert_select "#hq-stage input[name='started_at'][required]"
    assert_select "#hq-stage input[name='started_at'][value]", count: 0
    assert_select "#hq-stage input[name='timesheet[additional_notes]'][required]"

    # Blank note is rejected at 422 without loosening model validation, keeping what was typed
    # and preserving said=leaving from the referer.
    same_page_leaving = "http://www.example.com#{hq_shift_manage_path(@subject)}?said=leaving"
    patch hq_shift_manage_submit_correction_path(@subject, entry.id),
          params: { panel_form: "started", started_at: "17:30",
                    timesheet: { additional_notes: "" } },
          headers: { "HTTP_REFERER" => same_page_leaving }
    assert_response :unprocessable_entity
    assert_select "#hq-stage input[name='started_at'][value='17:30']"
    assert_select "#hq-stage a[href*='said=leaving']", text: "Cancel"
    assert_equal Timesheet::STATUS_UNVERIFIED, entry.reload.review_status

    # A time later than the recorded start (or > 12h earlier) is refused at 422 and nothing is saved.
    patch hq_shift_manage_submit_correction_path(@subject, entry.id),
          params: { panel_form: "started", started_at: "18:30",
                    timesheet: { additional_notes: "Typo later than start." } }
    assert_response :unprocessable_entity
    assert_select "#hq-stage", text: /Started At must be a 24-hour time, no more than 12 hours before the recorded start\./
    assert_equal Timesheet::STATUS_UNVERIFIED, entry.reload.review_status
    assert_nil entry.desired_on_duty

    # 17:30 on a shift starting 2026-08-30 18:02 saves 2026-08-30 17:30 and redirects with from=gear.
    patch hq_shift_manage_submit_correction_path(@subject, entry.id),
          params: { panel_form: "started", started_at: "17:30",
                    timesheet: { additional_notes: "Started before muster." } }
    assert_redirected_to hq_shift_manage_path(@subject, from: "gear")
    entry.reload
    assert_equal Timesheet::STATUS_PENDING, entry.review_status
    assert_equal Time.zone.local(2026, 8, 30, 17, 30, 0), entry.desired_on_duty

    # Midnight rollback from recorded on_duty (00:30 -> 23:45 the evening before).
    midnight_entry = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED,
                                       on_duty: Time.zone.local(2026, 8, 31, 0, 30, 0),
                                       off_duty: Time.zone.local(2026, 8, 31, 0, 40, 0))
    travel_to Time.zone.local(2026, 8, 31, 0, 45, 0)
    patch hq_shift_manage_submit_correction_path(@subject, midnight_entry.id),
          params: { panel_form: "started", started_at: "23:45",
                    timesheet: { additional_notes: "Started before midnight." } }
    assert_redirected_to hq_shift_manage_path(@subject, from: "gear")
    assert_equal Time.zone.local(2026, 8, 30, 23, 45, 0), midnight_entry.reload.desired_on_duty
  end

  test "Wrong Position inline form submits desired_position_id and redirects with from=gear" do
    entry = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED,
                              on_duty: 4.hours.ago, off_duty: 5.minutes.ago)
    desired = positions(:ood_position)
    PersonPosition.find_or_create_by!(person_id: @subject.id, position_id: desired.id)

    get hq_shift_manage_path(@subject, task: :shift, form: "position_wrong")
    assert_response :success
    assert_select "#hq-stage", text: /Which position was this shift for\?/
    assert_select "#hq-stage dt", text: "Position"
    assert_select "#hq-stage", text: /Position Now/, count: 0
    assert_select "#hq-stage .btn-primary", count: 1

    patch hq_shift_manage_submit_correction_path(@subject, entry.id),
          params: { panel_form: "position_wrong",
                    timesheet: { desired_position_id: desired.id,
                                 additional_notes: "Was OOD not Khaki." } }
    assert_redirected_to hq_shift_manage_path(@subject, from: "gear")
    entry.reload
    assert_equal Timesheet::STATUS_PENDING, entry.review_status
    assert_equal desired.id, entry.desired_position_id
  end

  test "failed inline correction redirects with error flash when entry is no longer being confirmed" do
    # Entry ended more than an hour ago is no longer in the confirm window.
    stale = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED,
                              on_duty: 8.hours.ago, off_duty: 2.hours.ago)
    patch hq_shift_manage_submit_correction_path(@subject, stale.id),
          params: { panel_form: "started", started_at: "08:00",
                    timesheet: { additional_notes: "" } }
    assert_redirected_to hq_shift_manage_path(@subject, from: "review")
    assert flash[:error].present?

    # Entry recently ended but already verified by another worker.
    verified = create_timesheet!(review_status: Timesheet::STATUS_VERIFIED,
                                 on_duty: 4.hours.ago, off_duty: 5.minutes.ago)
    patch hq_shift_manage_submit_correction_path(@subject, verified.id),
          params: { panel_form: "position_wrong",
                    timesheet: { desired_position_id: "", additional_notes: "" } }
    assert_redirected_to hq_shift_manage_path(@subject, from: "shift")
    assert flash[:error].present?
  end

  # --- Every Shift panel, off_site, not_allowed, and form whitelist ---------

  test "start panel with imminent slot, start_pick, and form=position" do
    dirt = Position.create!(title: "HQ Dirt", active: true, no_training_required: true)
    PersonPosition.create!(person_id: @subject.id, position_id: dirt.id)
    slot = Slot.create!(position_id: dirt.id, begins: 30.minutes.from_now,
                        ends: 6.hours.from_now, description: "Swing",
                        timezone: "America/Phoenix", max: 10, active: true)
    PersonSlot.create!(person_id: @subject.id, slot_id: slot.id)

    get hq_shift_manage_path(@subject)
    assert_response :success
    assert_unique_dom_ids
    assert_select "#hq-stage", text: /Are you here for your HQ Dirt shift at 12:30\?/
    assert_select "#hq-stage", text: /In 30 minutes/
    assert_select "#hq-stage .btn-primary", count: 1, text: "Start Shift"
    assert_select "#hq-stage a", text: "Different Position"

    get hq_shift_manage_path(@subject, task: :shift, form: "position")
    assert_response :success
    assert_select "#hq-stage", text: /Which position are you here for\?/
    assert_select "#hq-stage select[name='position_id'] option[value='']", text: "Select a position"
    assert_select "#hq-stage .btn-primary", count: 1
    assert_select "#hq-stage input[type='submit'][value='Start Shift']"
  end

  test "shiny penny and burn weekend recommendation notices appear on start, start_pick, on_duty, confirm, and ended and stay absent otherwise" do
    alpha = Position.find_or_create_by!(id: Position::ALPHA) do |pos|
      pos.title = "Alpha"
      pos.type = Position::TYPE_TRAINING
      pos.active = true
    end
    dirt = Position.create!(title: "HQ Dirt", active: true, no_training_required: true)
    PersonPosition.create!(person_id: @subject.id, position_id: dirt.id)

    # Absent when neither condition holds.
    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "#hq-stage", text: /Shiny Penny/, count: 0
    assert_select "#hq-stage", text: /Burn Weekend shift/, count: 0

    # Set up both conditions: active status with an Alpha timesheet, plus an
    # open Burn Weekend slot for a held position and no sign-up during Burn Weekend.
    create_timesheet!(position: alpha, review_status: Timesheet::STATUS_VERIFIED,
                      on_duty: 5.days.ago, off_duty: 5.days.ago + 4.hours)
    burn_start, burn_end = EventDate.retrieve_burn_weekend_period
    travel_to burn_start - 1.day
    burn_slot = Slot.create!(position_id: dirt.id, begins: burn_start + 2.hours,
                             ends: burn_start + 8.hours, description: "Burn",
                             timezone: "America/Phoenix", max: 10, active: true)
    imminent = Slot.create!(position_id: dirt.id, begins: 30.minutes.from_now,
                            ends: 6.hours.from_now, description: "Swing",
                            timezone: "America/Phoenix", max: 10, active: true)
    PersonSlot.create!(person_id: @subject.id, slot_id: imminent.id)

    # 1. start panel
    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "#hq-stage", text: /#{Regexp.escape(@subject.callsign)} is a Shiny Penny\. Welcome them to the department!/
    assert_select "#hq-stage", text: /Ask #{Regexp.escape(@subject.callsign)} if they are interested in rangering a Burn Weekend shift\./

    # 2. start_pick panel (form=position)
    get hq_shift_manage_path(@subject, task: :shift, form: "position")
    assert_response :success
    assert_select "#hq-stage", text: /is a Shiny Penny/
    assert_select "#hq-stage", text: /Burn Weekend shift/

    # 3. on_duty panel
    on_duty = create_timesheet!(position: dirt, review_status: Timesheet::STATUS_UNVERIFIED,
                                on_duty: 2.hours.ago, off_duty: nil)
    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "#hq-stage", text: /is a Shiny Penny/
    assert_select "#hq-stage", text: /Burn Weekend shift/

    # 4. confirm panel (default face)
    on_duty.update_columns(off_duty: 5.minutes.ago, review_status: Timesheet::STATUS_UNVERIFIED)
    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "#hq-stage", text: /is a Shiny Penny/
    assert_select "#hq-stage", text: /Burn Weekend shift/

    # 5. ended panel (no imminent slot so shift_panel is :ended)
    PersonSlot.where(person_id: @subject.id, slot_id: imminent.id).delete_all
    on_duty.update_columns(review_status: Timesheet::STATUS_VERIFIED)
    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "#hq-stage", text: /is a Shiny Penny/
    assert_select "#hq-stage", text: /Burn Weekend shift/

    # Restore on_duty for remaining checks.
    on_duty.update_columns(off_duty: nil)

    # Absent on non-shift panels (e.g. review).
    get hq_shift_manage_path(@subject, task: :review)
    assert_response :success
    assert_select "#hq-stage", text: /Shiny Penny/, count: 0
    assert_select "#hq-stage", text: /Burn Weekend shift/, count: 0

    # Absent once signed up for Burn Weekend (Shiny Penny still shown).
    PersonSlot.create!(person_id: @subject.id, slot_id: burn_slot.id)
    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "#hq-stage", text: /is a Shiny Penny/
    assert_select "#hq-stage", text: /Burn Weekend shift/, count: 0

    # Absent on confirm's inline correction face (form=started).
    on_duty.update_columns(off_duty: 5.minutes.ago, review_status: Timesheet::STATUS_UNVERIFIED)
    get hq_shift_manage_path(@subject, task: :shift, form: "started")
    assert_response :success
    assert_select "#hq-stage", text: /Shiny Penny/, count: 0
  end

  test "ended panel shows Marked correct with Un-Verify Entry, and Correction sent when pending" do
    entry = create_timesheet!(review_status: Timesheet::STATUS_VERIFIED,
                              on_duty: 4.hours.ago, off_duty: 5.minutes.ago)

    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "#hq-stage", text: /Marked correct\./
    assert_select "#hq-stage a", text: "Un-Verify Entry"
    assert_select "#hq-stage a", text: "Resume Shift"
    assert_select "#hq-stage-body-shift a", text: "Start Another Shift"
    assert_select "#hq-stage .btn-primary", count: 1

    entry.update_column(:review_status, Timesheet::STATUS_PENDING)
    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "#hq-stage", text: /Correction sent\./
    assert_select "#hq-stage .btn-primary", count: 1
  end

  test "not_allowed and off_site panels render one primary button and off_site blocks shift start" do
    @subject.update_columns(status: Person::SUSPENDED)
    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "#hq-stage", text: /cannot check in to a shift/
    assert_select "#hq-stage .btn-primary", count: 1, text: "Next Person"

    @subject.update_columns(status: Person::ACTIVE, on_site: false)
    get hq_shift_manage_path(@subject)
    assert_response :success
    assert_select "#hq-stage", text: /#{Regexp.escape(@subject.callsign)} is marked off site\./
    assert_select "#hq-stage", text: /Off Site:/, count: 0
    assert_select "#hq-stage .btn-primary", count: 1, text: "Begin On-Site Registration"

    # Visiting Shift while off site shows the same off-site panel instead of a start button.
    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "#hq-stage", text: /#{Regexp.escape(@subject.callsign)} is marked off site\./
    assert_select "#hq-stage .btn-primary", count: 1, text: "Begin On-Site Registration"
    assert_select "#hq-stage input[value='Start Shift']", count: 0
  end

  test "each form value is ignored when it does not fit the active panel" do
    # Off duty with no imminent slot (:start_pick): split and the correction forms do not fit.
    %w[split correction started position_wrong bogus].each do |bad_form|
      get hq_shift_manage_path(@subject, task: :shift, form: bad_form)
      assert_response :success
      assert_select "#hq-stage", text: /Which position are you here for\?/
    end

    # On duty (:on_duty): position and the correction forms do not fit.
    create_timesheet!(review_status: Timesheet::STATUS_VERIFIED, on_duty: 2.hours.ago, off_duty: nil)
    %w[position correction started position_wrong].each do |bad_form|
      get hq_shift_manage_path(@subject, task: :shift, form: bad_form)
      assert_response :success
      assert_select "#hq-stage", text: /Are you finished with your/
    end

    # Confirm-needed with nobody on duty: split does not fit, but position opens the pick list
    # while the rail stays Confirm.
    Timesheet.where(person_id: @subject.id).update_all(off_duty: 5.minutes.ago,
                                                       review_status: Timesheet::STATUS_UNVERIFIED)
    get hq_shift_manage_path(@subject, task: :shift, form: "split")
    assert_response :success
    assert_select "#hq-stage", text: /Is that right\?/
    assert_select "#hq-stage a", text: "Start Another Shift"

    get hq_shift_manage_path(@subject, task: :shift, form: "position")
    assert_response :success
    assert_select "#hq-stage", text: /Which position are you here for\?/
    assert_select "nav a[data-task='shift']", text: /Confirm /
  end

  test "unreviewed split entry offers Go to Current Shift, form=current shows End Shift, form=split shows split form" do
    first_pos = Position.create!(title: "HQ Dirt", active: true, no_training_required: true)
    second_pos = Position.create!(title: "HQ Tech Ops", active: true, no_training_required: true)
    PersonPosition.create!(person_id: @subject.id, position_id: first_pos.id)
    PersonPosition.create!(person_id: @subject.id, position_id: second_pos.id)
    first = create_timesheet!(position: first_pos, review_status: Timesheet::STATUS_UNVERIFIED,
                              on_duty: 3.hours.ago, off_duty: 5.minutes.ago)
    second = create_timesheet!(position: second_pos, review_status: Timesheet::STATUS_UNVERIFIED,
                               on_duty: 5.minutes.ago, off_duty: nil)
    second.update_column(:previous_timesheet_id, first.id)

    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "#hq-stage a", text: "Go to Current Shift"

    get hq_shift_manage_path(@subject, task: :shift, form: "current")
    assert_response :success
    assert_select "#hq-stage .btn-primary", text: "End Shift"
    assert_select "nav a[data-task='shift']", text: /Confirm HQ Dirt/

    get hq_shift_manage_path(@subject, task: :shift, form: "split")
    assert_response :success
    assert_select "#hq-stage", text: /Which position are you going to\?/
    assert_select "nav a[data-task='shift']", text: /Confirm HQ Dirt/
  end

  test "hat_rack blocks Alpha check-in for non-Mentor, no_positions marks Shift none, and blocked hides Resume Shift" do
    @subject.update_columns(status: Person::ALPHA)
    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "nav a[data-task='shift']", text: /May not check in/
    assert_select "#hq-stage", text: /cannot check in to a shift\./

    @subject.update_columns(status: Person::ACTIVE)
    PersonPosition.where(person_id: @subject.id).delete_all
    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "nav a[data-task='shift']", text: /No positions to check in to/
    assert_select "#hq-stage", text: /No positions are available for check-in\./

    # Suspended person sees no Resume Shift button on _confirm or _ended.
    ended = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED,
                              on_duty: 4.hours.ago, off_duty: 5.minutes.ago)
    @subject.update_columns(status: Person::SUSPENDED)
    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "#hq-stage a", text: "Resume Shift", count: 0
    assert_select "#hq-stage h3", text: "Back on Shift", count: 0

    ended.update_columns(review_status: Timesheet::STATUS_VERIFIED)
    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "#hq-stage a", text: "Resume Shift", count: 0
  end

  # --- Referer said propagation & safety ------------------------------------

  test "said is kept from same-page referer, dropped after a shift start, and ignored from foreign or malformed referers" do
    entry = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED)
    same_page = "http://www.example.com#{hq_shift_manage_path(@subject)}?said=leaving&task=review&extra=1"

    patch hq_shift_manage_verify_timesheet_path(@subject, entry.id),
          headers: { "HTTP_REFERER" => same_page }
    assert_redirected_to hq_shift_manage_path(@subject, from: "review", said: "leaving")

    # Foreign host referer is ignored.
    patch hq_shift_manage_unverify_timesheet_path(@subject, entry.id),
          headers: { "HTTP_REFERER" => "https://evil.example#{hq_shift_manage_path(@subject)}?said=leaving" }
    assert_redirected_to hq_shift_manage_path(@subject, from: "review")

    # Different path on same host is ignored.
    patch hq_shift_manage_verify_timesheet_path(@subject, entry.id),
          headers: { "HTTP_REFERER" => "http://www.example.com#{hq_shift_manage_path(@viewer)}?said=leaving" }
    assert_redirected_to hq_shift_manage_path(@subject, from: "review")

    # Malformed referer is ignored without raising.
    patch hq_shift_manage_unverify_timesheet_path(@subject, entry.id),
          headers: { "HTTP_REFERER" => "http://[invalid referer" }
    assert_redirected_to hq_shift_manage_path(@subject, from: "review")

    # Conflicting nested-query type (?said=a&said[b]=c -> Rack::BadRequest) is ignored.
    patch hq_shift_manage_verify_timesheet_path(@subject, entry.id),
          headers: { "HTTP_REFERER" => "http://www.example.com#{hq_shift_manage_path(@subject)}?said=a&said[b]=c" }
    assert_redirected_to hq_shift_manage_path(@subject, from: "review")

    # Invalid UTF-8 byte sequence (?said=%FF) is ignored without raising.
    patch hq_shift_manage_unverify_timesheet_path(@subject, entry.id),
          headers: { "HTTP_REFERER" => "http://www.example.com#{hq_shift_manage_path(@subject)}?said=%FF" }
    assert_redirected_to hq_shift_manage_path(@subject, from: "review")

    # A started shift drops said.
    pos = Position.create!(title: "HQ Dirt", active: true, no_training_required: true)
    PersonPosition.create!(person_id: @subject.id, position_id: pos.id)
    post hq_shift_manage_shift_start_path(@subject),
         params: { position_id: pos.id },
         headers: { "HTTP_REFERER" => same_page }
    assert_redirected_to hq_shift_manage_path(@subject, from: "shift")
  end

  # --- Step 4 panels: Gear, Pogs, Site --------------------------------------

  test "Radios & Gear lists what a person may have only when it is known, signed for and allowed" do
    Setting.find_or_create_by(name: Setting::RADIO_INFO_AVAILABLE).update!(value: "false")
    Rails.cache.clear
    create_timesheet!(review_status: Timesheet::STATUS_VERIFIED, on_duty: 2.hours.ago, off_duty: nil)
    listed = lambda do
      get hq_shift_manage_path(@subject, task: :gear)
      assert_response :success
      assert_select "#hq-stage h3", text: /May Have/, count: css_select("#hq-stage ul.list-bulleted").size
      css_select("#hq-stage ul.list-bulleted li").map { |li| li.text.squish }
    end

    # Not signed, then signed before the radio information is in.
    assert_empty listed.call
    PersonAgreement.create!(person_id: @subject.id, year: Current.year,
                            agreement_tag: Document::RADIO_CHECKOUT_AGREEMENT_TAG)
    assert_empty listed.call

    # Signed, with no extra shift radio.
    Setting.find_by(name: Setting::RADIO_INFO_AVAILABLE).update!(value: "true")
    Rails.cache.clear
    assert_equal ["Shift radios only, returned after each shift"], listed.call

    @subject.update_columns(status: Person::SUSPENDED)
    assert_empty listed.call
    @subject.update_columns(status: Person::ACTIVE)

    # An event radio, before and after it is handed out.
    Provision.create!(person: @subject, type: Provision::EVENT_RADIO, status: Provision::AVAILABLE,
                      source_year: Current.year, expires_on: Date.new(Current.year, 12, 31))
    assert_equal ["1 event radio, kept until the end of the event"], listed.call
    issue_event_radio!
    assert_equal ["1 event radio, already checked out"], listed.call

    # A specialized radio takes the event radio's place.
    group = AssetGroup.create!(type: Asset::TYPE_RADIO, title: "Command Operations")
    Provision.create!(person: @subject, type: Provision::RADIO_GROUP, asset_group: group,
                      status: Provision::AVAILABLE, source_year: Current.year)
    Asset.find_by!(barcode: "HQEVENT1").update_columns(asset_group_id: group.id)
    assert_equal ["A specialized radio from Command Operations, already checked out"], listed.call
  end

  test "the gear panel names radio grants and has exactly one primary button with or without agreement" do
    Setting.find_or_create_by(name: Setting::RADIO_INFO_AVAILABLE).update!(value: "true")
    Rails.cache.clear
    group = AssetGroup.create!(type: Asset::TYPE_RADIO, title: "Command Operations")
    Provision.create!(person: @subject, type: Provision::RADIO_SHIFT, status: Provision::AVAILABLE, source_year: 2026)
    Provision.create!(person: @subject, type: Provision::RADIO_GROUP, asset_group: group,
                      status: Provision::AVAILABLE, source_year: 2026)

    get hq_shift_manage_path(@subject, task: :gear)
    assert_response :success
    assert_unique_dom_ids
    assert_select "nav a[data-task='gear']", text: /Agreement not signed/
    assert_select "#hq-stage", text: /Do not give #{Regexp.escape(@subject.callsign)} a radio yet\./
    assert_select "#hq-stage", text: /Scan it first/, count: 0
    assert_select "#hq-stage input#checkout-barcode", count: 0
    assert_select "#hq-stage .btn-primary", count: 1
    assert_select "#hq-stage a[href='#{hq_shift_manage_path(@subject, from: :pogs)}']", text: "Continue"
    assert_select "#hq-stage a", text: "No Radio Needed", count: 0

    # When Radios & Gear (unsigned agreement) is the only open task, primary is Next Person.
    on_duty = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED, on_duty: 5.minutes.ago, off_duty: nil)
    get hq_shift_manage_path(@subject, task: :gear)
    assert_response :success
    assert_select "#hq-stage button.btn-primary", text: "Next Person"
    assert_select "#hq-stage a", text: "Continue", count: 0

    PersonAgreement.create!(person_id: @subject.id, year: Current.year,
                            agreement_tag: Document::RADIO_CHECKOUT_AGREEMENT_TAG)
    get hq_shift_manage_path(@subject, task: :gear)
    assert_response :success
    assert_select "#hq-stage", text: /Hand #{Regexp.escape(@subject.callsign)} 2 shift radios\. Scan it first\./
    assert_equal ["Shift radios, returned after each shift", "1 additional shift radio",
                  "A specialized radio from Command Operations"],
                 css_select("#hq-stage ul.list-bulleted li").map { |li| li.text.squish }
    assert_select "#hq-stage input#checkout-barcode", count: 1
    assert_select "#hq-stage input[type='submit'][value='Check Out Radio'].btn-primary", count: 1
    assert_select "#hq-stage .btn-primary", count: 1
    assert_select "#hq-stage a", text: "No Radio Needed"

    # After issuing 1 of 2 shift radios while on duty, the first shows as a row
    # and the prompt asks for 1 more.
    assert on_duty
    first_radio = Asset.create!(barcode: "1142", type: Asset::TYPE_RADIO, year: Current.year, shift_only: true)
    PersonAsset.create!(person_id: @subject.id, asset_id: first_radio.id, checked_out: 2.minutes.ago)
    get hq_shift_manage_path(@subject, task: :gear)
    assert_response :success
    assert_select "#hq-stage", text: /Hand #{Regexp.escape(@subject.callsign)} 1 more shift radio\. Scan it first\./
    assert_select "#hq-stage", text: /Radio 1142/
    assert_select "#hq-stage a", text: "Change Attachment"

    # Event radio allowance reads "1 event radio".
    PersonAsset.where(person_id: @subject.id).delete_all
    Provision.create!(person: @subject, type: Provision::EVENT_RADIO, status: Provision::AVAILABLE,
                      source_year: Current.year, expires_on: Date.new(Current.year, 12, 31))
    get hq_shift_manage_path(@subject, task: :gear)
    assert_response :success
    assert_select "#hq-stage", text: /Hand #{Regexp.escape(@subject.callsign)} 1 event radio\. Scan it first\./
  end

  test "gear panels cover gear_out, collect (single, multiple, kept, non-radio, scan), ask_radio, and event radio only when leaving" do
    PersonAgreement.create!(person_id: @subject.id, year: Current.year,
                            agreement_tag: Document::RADIO_CHECKOUT_AGREEMENT_TAG)

    # 1. Just started shift with 1 shift radio -> gear_out says all set & brings back after shift.
    on_duty = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED, on_duty: 5.minutes.ago, off_duty: nil)
    shift_radio = Asset.create!(barcode: "1142", type: Asset::TYPE_RADIO, year: Current.year, shift_only: true)
    shift_pa = PersonAsset.create!(person_id: @subject.id, asset_id: shift_radio.id, checked_out: 4.minutes.ago)

    get hq_shift_manage_path(@subject, task: :gear)
    assert_response :success
    assert_unique_dom_ids
    assert_select "#hq-stage", text: /You are all set\. Bring radio 1142 back after your shift\./
    assert_select "#hq-stage label", text: /Scan More Gear/
    assert_select "#hq-stage .btn-primary", count: 1

    # 2. Burn Perimeter on duty shows Burn Perimeter notice on gear_out.
    burn_pos = Position.find_or_create_by!(id: Position::BURN_PERIMETER) do |pos|
      pos.title = "Burn Perimeter"
      pos.active = true
      pos.no_training_required = true
    end
    on_duty.update_columns(position_id: burn_pos.id)
    get hq_shift_manage_path(@subject, task: :gear)
    assert_response :success
    assert_select "#hq-stage", text: /Radio May Not Be Required/

    # 3. Collect single radio + kept event radio (event radio NOT collected until leaving).
    on_duty.update_columns(position_id: positions(:khaki_supervisor).id,
                           on_duty: 6.hours.ago, off_duty: 5.minutes.ago,
                           review_status: Timesheet::STATUS_VERIFIED)
    Setting.find_or_create_by(name: Setting::RADIO_INFO_AVAILABLE).update!(value: "true")
    Rails.cache.clear
    Provision.create!(person: @subject, type: Provision::EVENT_RADIO, status: Provision::AVAILABLE,
                      source_year: Current.year, expires_on: Date.new(Current.year, 12, 31))
    event_radio = Asset.create!(barcode: "2201", type: Asset::TYPE_RADIO, year: Current.year, shift_only: false)
    PersonAsset.create!(person_id: @subject.id, asset_id: event_radio.id, checked_out: 1.day.ago)

    get hq_shift_manage_path(@subject, task: :gear)
    assert_response :success
    assert_select "#hq-stage", text: /May I have radio 1142 back\?/
    assert_select "#hq-stage .btn-primary", count: 1, text: "Check In Radio 1142"
    assert_select "#hq-stage", text: /Keeps event radio 2201 until the end of the event\./
    assert_select "#hq-stage a", text: "Change Attachment"
    assert_select "#hq-stage a", text: "Check out something else"

    # Non-radio item uses its label, and several items ask for "these 2 items".
    key = Asset.create!(barcode: "22", type: Asset::TYPE_KEY, year: Current.year, shift_only: true)
    PersonAsset.create!(person_id: @subject.id, asset_id: key.id, checked_out: 4.hours.ago)
    get hq_shift_manage_path(@subject, task: :gear)
    assert_response :success
    assert_select "#hq-stage", text: /May I have these 2 items back\?/
    assert_select "#hq-stage a", text: "Check In", count: 1 # second row carries secondary Check In

    shift_pa.update!(checked_in: Current.time)
    get hq_shift_manage_path(@subject, task: :gear)
    assert_response :success
    assert_select "#hq-stage", text: /May I have Key 22 back\?/
    assert_select "#hq-stage .btn-primary", count: 1, text: "Check In Key 22"

    # Event radio is collected ONLY when leaving.
    PersonAsset.where(asset_id: key.id).update_all(checked_in: Current.time)
    get hq_shift_manage_path(@subject, task: :gear)
    assert_response :success
    assert_select "#hq-stage", text: /May I have radio 2201 back\?/, count: 0

    get hq_shift_manage_path(@subject, task: :gear, said: "leaving")
    assert_response :success
    assert_select "#hq-stage", text: /May I have radio 2201 back\?/
    assert_select "#hq-stage .btn-primary", count: 1, text: "Check In Radio 2201"

    # form=scan on collect renders barcode form with "Back to Radios & Gear" (not "Cancel").
    get hq_shift_manage_path(@subject, task: :gear, form: "scan", said: "leaving")
    assert_response :success
    assert_select "#hq-stage", text: /Scan what #{Regexp.escape(@subject.callsign)} is taking\./
    assert_select "#hq-stage input#checkout-barcode", count: 1
    assert_select "#hq-stage a", text: "Back to Radios & Gear"
    assert_select "#hq-stage a", text: "Cancel", count: 0
    assert_select "#hq-stage .btn-primary", count: 1

    # A shift_only kept item (e.g. just started shift while an over-allowance event radio is collected)
    # says "until the end of the shift" rather than "until the end of the event".
    on_duty.update_columns(on_duty: 5.minutes.ago, off_duty: nil)
    shift_pa.update!(checked_in: nil)
    extra_event = Asset.create!(barcode: "2202", type: Asset::TYPE_RADIO, year: Current.year, shift_only: false)
    PersonAsset.create!(person_id: @subject.id, asset_id: extra_event.id, checked_out: 1.hour.ago)
    get hq_shift_manage_path(@subject, task: :gear)
    assert_response :success
    assert_select "#hq-stage", text: /May I have radio 2202 back\?/
    assert_select "#hq-stage", text: /Keeps shift radio 1142 until the end of the shift\./
    assert_select "#hq-stage", text: /Keeps event radio 2201 until the end of the event\./

    # 4. ask_radio when a non-Burn-Perimeter shift just ended with no radio held or returned during shift.
    on_duty.update_columns(on_duty: 6.hours.ago, off_duty: 5.minutes.ago, review_status: Timesheet::STATUS_VERIFIED)
    PersonAsset.where(person_id: @subject.id).delete_all
    get hq_shift_manage_path(@subject)
    assert_response :success
    assert_select "nav a[data-task='gear'][aria-current='true']", text: /Ask about a radio/
    assert_select "#hq-stage", text: /Do you have a radio to return\?/
    assert_select "#hq-stage .btn-primary", count: 1, text: "No Radio to Return"
    assert_select "#hq-stage a", text: "Check Out a Radio"

    get hq_shift_manage_path(@subject, task: :gear, form: "scan")
    assert_response :success
    assert_select "#hq-stage", text: /Scan what #{Regexp.escape(@subject.callsign)} is taking\./
  end

  test "pogs and site step-4 panels render with exactly one primary button" do
    get hq_shift_manage_path(@subject, task: :pogs)
    assert_response :success
    assert_select "#hq-stage .btn-primary", count: 1
    assert_select "#hq-stage", text: /Meal pogs are handled at the end of the shift\./
    assert_select "#hq-stage", text: /Shower pog: one for every 40 hours on duty\./
    assert_select "#hq-stage a", text: /Show all/, count: 0
    assert_select "button", text: /How This Page Works/

    get hq_shift_manage_path(@subject, task: :site)
    assert_response :success
    assert_select "#hq-stage .btn-primary", count: 1
    assert_select "#hq-stage", text: /has no more sign-ups for #{Current.year}/
    assert_select "#hq-stage a", text: "Start Site Check-Out"
    assert_select "button", text: /How This Page Works/, count: 0

    # When no task is open (all clear), Continue becomes Next Person.
    @subject.update_columns(status: Person::SUSPENDED)
    get hq_shift_manage_path(@subject, task: :gear)
    assert_response :success
    assert_select "#hq-stage button", text: "Next Person"
  end

  test "pog panel covers 1 pog, 2 pogs with split chain, double-press guard, meal pass, mentor, shower BMID, and history" do
    Setting.find_or_create_by(name: Setting::MEAL_HALF_POG_ENABLED).update!(value: "true")
    Rails.cache.clear
    Bmid.where(person_id: @subject.id).delete_all
    Provision.where(person_id: @subject.id).delete_all

    # Split shift totaling 10h 15m -> 2 meal pogs due.
    first_pos = Position.create!(title: "HQ Tech Ops", active: true, no_training_required: true)
    first = create_timesheet!(position: first_pos, review_status: Timesheet::STATUS_VERIFIED,
                              on_duty: 10.hours.ago - 15.minutes, off_duty: 5.hours.ago)
    second = create_timesheet!(review_status: Timesheet::STATUS_VERIFIED,
                               on_duty: 5.hours.ago, off_duty: 5.minutes.ago)
    second.update_column(:previous_timesheet_id, first.id)
    # Return a shift radio so ask_radio does not intercept before pogs.
    radio = Asset.create!(barcode: "1142", type: Asset::TYPE_RADIO, year: Current.year, shift_only: true)
    PersonAsset.create!(person_id: @subject.id, asset_id: radio.id,
                        checked_out: first.on_duty, checked_in: second.off_duty)

    get hq_shift_manage_path(@subject)
    assert_response :success
    assert_unique_dom_ids
    assert_select "#hq-stage", text: /Pog 1 of 2/
    assert_select "#hq-stage", text: /Give #{Regexp.escape(@subject.callsign)} 2 meal pogs\./
    assert_select "#hq-stage", text: /counting HQ Tech Ops before the split/
    assert_select "#hq-stage .btn-primary", count: 1, text: "Record Meal Pog"
    assert_select "#hq-stage a", text: "Record Shower Pog"
    assert_select "#hq-stage a", text: "No Pog Needed"
    assert_select "#hq-stage-body-pogs a", text: "Record 1/2 Meal Pog"

    # First press (due=1) links to ended entry and advances to Pog 2 of 2. The person row is
    # locked, so two workers pressing at once cannot both record the same pog.
    assert_difference -> { PersonPog.count }, 1 do
      assert_queries_match(/FROM `person`.*FOR UPDATE/, count: 1) do
        post hq_shift_manage_pogs_path(@subject, due: 1, timesheet_id: second.id)
      end
    end
    assert_redirected_to hq_shift_manage_path(@subject, from: "pogs")
    assert_equal second.id, PersonPog.order(:id).last.timesheet_id

    follow_redirect!
    assert_select "#hq-stage", text: /Pog 2 of 2/
    assert_select "#hq-stage", text: /Give #{Regexp.escape(@subject.callsign)} 1 more meal pog\./
    assert_select "#hq-stage", text: /Last pog:\s+Meal Pog,/
    assert_select "#hq-stage a", text: "Show all pogs (1)"

    # Second press (due=1) records the 2nd pog.
    assert_difference -> { PersonPog.count }, 1 do
      post hq_shift_manage_pogs_path(@subject, due: 1, timesheet_id: second.id)
    end
    assert_redirected_to hq_shift_manage_path(@subject, from: "pogs")

    # Double press (due=1) when 0 left due records nothing and warns.
    assert_no_difference -> { PersonPog.count } do
      post hq_shift_manage_pogs_path(@subject, due: 1, timesheet_id: second.id)
    end
    assert_redirected_to hq_shift_manage_path(@subject, from: "pogs")
    assert_equal "No more meal pogs are due for this shift. Nothing was recorded.", flash[:warning]

    # Missing timesheet_id on due=1 records nothing and warns.
    assert_no_difference -> { PersonPog.count } do
      post hq_shift_manage_pogs_path(@subject, due: 1)
    end
    assert_equal "No more meal pogs are due for this shift. Nothing was recorded.", flash[:warning]

    # All given state on pogs panel.
    get hq_shift_manage_path(@subject, task: :pogs)
    assert_response :success
    assert_select "#hq-stage", text: /has both meal pogs for this shift\./
    assert_select "#hq-stage a", text: "Show all pogs (2)"

    # Cancelled newest pog is skipped by "Last pog" while still counted in "Show all pogs (N)",
    # and a half-meal pog displays its label ("1/2 Meal Pog"), not the raw column value.
    PersonPog.where(person_id: @subject.id).delete_all
    half = PersonPog.create!(person_id: @subject.id, issued_by_id: @viewer.id,
                             pog: PersonPog::POG_HALF_MEAL, status: PersonPog::STATUS_ISSUED,
                             created_at: 2.hours.ago)
    PersonPog.create!(person_id: @subject.id, issued_by_id: @viewer.id,
                      pog: PersonPog::POG_SHOWER, status: PersonPog::STATUS_CANCELLED,
                      notes: "Mistake", created_at: 1.hour.ago)
    get hq_shift_manage_path(@subject, task: :pogs)
    assert_response :success
    assert_select "#hq-stage", text: /Last pog:\s+1\/2 Meal Pog,/
    assert_select "#hq-stage", text: /half-meal/, count: 0
    assert_select "#hq-stage a", text: "Show all pogs (2)"

    # When only cancelled pogs exist, "Last pog:" is omitted but the history link remains.
    half.update!(status: PersonPog::STATUS_CANCELLED, notes: "Also cancelled")
    get hq_shift_manage_path(@subject, task: :pogs)
    assert_response :success
    assert_select "#hq-stage", text: /Last pog:/, count: 0
    assert_select "#hq-stage a", text: "Show all pogs (2)"

    # History view (form=pogs) uses rows (no table) with Back button.
    PersonPog.create!(person_id: @subject.id, issued_by_id: @viewer.id,
                      pog: PersonPog::POG_MEAL, status: PersonPog::STATUS_ISSUED)
    get hq_shift_manage_path(@subject, task: :pogs, form: "pogs")
    assert_response :success
    assert_select "#hq-stage table", count: 0
    assert_select "#hq-stage a", text: "Edit Note", count: 1
    assert_select "#hq-stage a", text: "Cancel Pog", count: 1
    assert_select "#hq-stage .btn-primary", count: 1, text: "Back to Meals & Showers"

    # Meal pass + Wet Spot BMID (from usable provisions): >= 5h30m gets green check; short shift gets clock.
    Provision.create!(person: @subject, type: Provision::MEALS, status: Provision::AVAILABLE,
                      pre_event_meals: true, event_week_meals: true, post_event_meals: true,
                      source_year: Current.year, expires_on: Date.new(Current.year, 12, 31))
    Provision.create!(person: @subject, type: Provision::WET_SPOT, status: Provision::AVAILABLE,
                      source_year: Current.year, expires_on: Date.new(Current.year, 12, 31))
    get hq_shift_manage_path(@subject, task: :pogs)
    assert_response :success
    assert_select "#hq-stage", text: /Do not give #{Regexp.escape(@subject.callsign)} a meal pog\./
    assert_select "#hq-stage", text: /Has a BMID meal pass for /
    assert_select "#hq-stage", text: /No shower pog: has a Wet Spot Access BMID\./
    assert_select "#hq-stage li .fa-circle-check", count: 1
    assert_select "#hq-stage a.btn-primary[href*='said=no_pog']", text: /Continue to Site Check-Out/

    # Short shift (3 hours) with meal pass uses the clock icon, not a green check.
    second.update_columns(previous_timesheet_id: nil, on_duty: 3.hours.ago, off_duty: 5.minutes.ago)
    get hq_shift_manage_path(@subject, task: :pogs)
    assert_response :success
    assert_select "#hq-stage li .fa-circle-check", count: 0
    assert_select "#hq-stage li .fa-clock", minimum: 1

    # Mentor, Sandman, and Gerlach Patrol show warning callouts on no_pog and pogs_later.
    Provision.where(person_id: @subject.id).delete_all
    mentor_pos = Position.find_or_create_by!(id: Position::MENTOR) do |pos|
      pos.title = "Mentor"
      pos.active = true
      pos.no_training_required = true
    end
    second.update_columns(position_id: mentor_pos.id)
    get hq_shift_manage_path(@subject, task: :pogs)
    assert_response :success
    assert_select "#hq-stage", text: /Mentor shifts get their meal pogs from the Mentors, not the HQ Window\./

    sandman_pos = Position.find_or_create_by!(id: Position::SANDMAN) do |pos|
      pos.title = "Sandman"
      pos.active = true
      pos.no_training_required = true
    end
    second.update_columns(position_id: sandman_pos.id, off_duty: nil)
    get hq_shift_manage_path(@subject, task: :pogs)
    assert_response :success
    assert_select "#hq-stage", text: /Sandman shifts get their meal pogs from their Cadre, not the HQ Window\./
  end

  test "due=1 records against the shown entry 61 minutes after ending, while on another shift, and under groundhog day" do
    Bmid.where(person_id: @subject.id).delete_all
    Provision.where(person_id: @subject.id).delete_all
    old_ended = create_timesheet!(review_status: Timesheet::STATUS_VERIFIED,
                                  on_duty: 7.hours.ago - 10.minutes, off_duty: 61.minutes.ago)
    create_timesheet!(position: positions(:ood_position), review_status: Timesheet::STATUS_UNVERIFIED,
                      on_duty: 10.minutes.ago, off_duty: nil)

    assert_difference -> { PersonPog.count }, 1 do
      post hq_shift_manage_pogs_path(@subject, due: 1, timesheet_id: old_ended.id)
    end
    assert_equal old_ended.id, PersonPog.order(:id).last.timesheet_id

    # Pressing a second time for the same one-pog shift records nothing.
    assert_no_difference -> { PersonPog.count } do
      post hq_shift_manage_pogs_path(@subject, due: 1, timesheet_id: old_ended.id)
    end
    assert_equal "No more meal pogs are due for this shift. Nothing was recorded.", flash[:warning]

    # Groundhog Day a year back: recorded pog is counted immediately on the next desk and blocks a 2nd press.
    Timesheet.where(person_id: @subject.id).delete_all
    PersonPog.where(person_id: @subject.id).delete_all
    previous_ghd = ENV.fetch("RANGER_CLUBHOUSE_GROUNDHOG_DAY_TIME", nil)
    ghd_time = Time.zone.local(2025, 8, 30, 12, 0, 0)
    ENV["RANGER_CLUBHOUSE_GROUNDHOG_DAY_TIME"] = ghd_time.strftime("%Y-%m-%d %H:%M:%S")
    Current.groundhog_day_time = ghd_time
    gh_ended = create_timesheet!(review_status: Timesheet::STATUS_VERIFIED,
                                 on_duty: ghd_time - 6.hours - 10.minutes, off_duty: ghd_time - 5.minutes)
    assert_difference -> { PersonPog.count }, 1 do
      post hq_shift_manage_pogs_path(@subject, due: 1, timesheet_id: gh_ended.id)
    end
    get hq_shift_manage_path(@subject, task: :pogs)
    assert_response :success
    assert_select "nav a[data-task='pogs']", text: /1 meal pog given/

    assert_no_difference -> { PersonPog.count } do
      post hq_shift_manage_pogs_path(@subject, due: 1, timesheet_id: gh_ended.id)
    end
  ensure
    if previous_ghd.nil?
      ENV.delete("RANGER_CLUBHOUSE_GROUNDHOG_DAY_TIME")
    else
      ENV["RANGER_CLUBHOUSE_GROUNDHOG_DAY_TIME"] = previous_ghd
    end
    Current.groundhog_day_time = nil
    Current.reset
  end

  test "site check-out panels cover ask_done, leaving with outstanding items, ready, applicant ready, off_site, and back" do
    ended = create_timesheet!(review_status: Timesheet::STATUS_VERIFIED,
                              on_duty: 4.hours.ago, off_duty: 5.minutes.ago)
    radio = Asset.create!(barcode: "1142", type: Asset::TYPE_RADIO, year: Current.year, shift_only: true)
    PersonAsset.create!(person_id: @subject.id, asset_id: radio.id,
                        checked_out: ended.on_duty, checked_in: ended.off_duty)

    # 1. ask_done
    get hq_shift_manage_path(@subject)
    assert_response :success
    assert_select "#hq-stage", text: /Are you done rangering for this year\?/
    assert_select "#hq-stage", text: /has no more sign-ups for #{Current.year}\./
    assert_select "#hq-stage .btn-primary", count: 1, text: "Yes, Done for the Year"
    assert_select "#hq-stage a", text: "No, Coming Back"

    # 2. back (coming_back): shows "Every task for this check-out is done." only when next_task is nil.
    get hq_shift_manage_path(@subject, from: :site, said: "coming_back")
    assert_response :success
    assert_select "#hq-stage", text: /Thank you\. See you next shift!/
    assert_select "#hq-stage", text: /Every task for this check-out is done\./
    assert_select "#hq-stage .btn-primary", count: 1, text: "Next Person"

    # 3. ready (leaving with 0 outstanding)
    get hq_shift_manage_path(@subject, task: :site, said: "leaving")
    assert_response :success
    assert_select "#hq-stage", text: /Thank you for rangering this year!/
    assert_select "#hq-stage", text: /Messages delivered/
    assert_select "#hq-stage", text: /Timesheet reviewed/
    assert_select "#hq-stage", text: /Radios and gear returned/
    assert_select "#hq-stage a.btn-primary[data-turbo-confirm]", count: 0
    assert_select "#hq-stage .btn-primary", count: 1, text: "Mark Off Site"
    assert_select "#hq-stage a[href='#{hq_shift_manage_path(@subject, task: :site)}']", text: "Not Done Yet"

    # Applicant omits "Messages delivered" on ready.
    @subject.update_columns(status: Person::PROSPECTIVE)
    get hq_shift_manage_path(@subject, task: :site, said: "leaving")
    assert_response :success
    assert_select "#hq-stage", text: /Messages delivered/, count: 0
    assert_select "#hq-stage", text: /Timesheet reviewed/
    @subject.update_columns(status: Person::ACTIVE)

    # 4. leaving with outstanding items + remaining sign-up (not counted as item).
    sender = person(:retired_ranger)
    PersonMessage.create!(message_type: PersonMessage::MESSAGE_TYPE_CONTACT, person_id: @subject.id,
                          creator_person_id: sender.id, sender_person_id: sender.id,
                          sender_type: PersonMessage::SENDER_TYPE_PERSON, subject: "Note", body: "Hi")
    event_radio = Asset.create!(barcode: "2201", type: Asset::TYPE_RADIO, year: Current.year, shift_only: false)
    PersonAsset.create!(person_id: @subject.id, asset_id: event_radio.id, checked_out: 1.day.ago)
    future_slot = Slot.create!(position_id: positions(:khaki_supervisor).id, begins: 2.days.from_now,
                               ends: 2.days.from_now + 6.hours, description: "Later",
                               timezone: "America/Phoenix", max: 10, active: true)
    PersonSlot.create!(person_id: @subject.id, slot_id: future_slot.id)

    get hq_shift_manage_path(@subject, task: :site, said: "leaving")
    assert_response :success
    assert_select "#hq-stage", text: /Clear these 2 items before #{Regexp.escape(@subject.callsign)} leaves\./
    assert_select "#hq-stage", text: /Still signed up for 1 shift\./
    assert_select "#hq-stage .btn-primary", count: 1, text: "Start with Messages"
    assert_select "#hq-stage a", text: "Deliver"
    assert_select "#hq-stage a", text: "Collect"
    assert_select "#hq-stage", text: /Mark #{Regexp.escape(@subject.callsign)} off site anyway\?/, count: 0
    assert_select "#hq-stage .button-row a[data-turbo-confirm*='Mark #{Regexp.escape(@subject.callsign)} off site anyway?']" \
                  "[data-turbo-confirm*='They still have: 1 message to deliver, event radio 2201 to collect.']" \
                  "[data-turbo-confirm*='Do this only if the HQ Lead agrees.']" \
                  "[data-turbo-confirm*='>Mark Off Site Anyway<']",
                  text: "Mark Off Site Anyway"
    assert_select "#hq-stage a[href='#{hq_shift_manage_path(@subject, task: :site)}']", text: "Not Done Yet"

    # back when another task is still open omits "Every task for this check-out is done.".
    get hq_shift_manage_path(@subject, task: :site, said: "coming_back")
    assert_response :success
    assert_select "#hq-stage", text: /Thank you\. See you next shift!/
    assert_select "#hq-stage", text: /Every task for this check-out is done\./, count: 0
    assert_select "#hq-stage .btn-primary", text: "Continue to Messages"

    # 5. off_site right after Mark Off Site Anyway lists still-open items instead of "Nothing is left to do.".
    @subject.update_columns(on_site: false)
    get hq_shift_manage_path(@subject, from: :site, said: "leaving")
    assert_response :success
    assert_select "#hq-stage", text: /#{Regexp.escape(@subject.callsign)} is checked out for the year\./
    assert_select "#hq-stage", text: /Still open: 1 message to deliver, event radio 2201 to collect\./
    assert_select "#hq-stage", text: /Nothing is left to do\./, count: 0
    assert_select "#hq-stage .btn-primary", count: 1, text: "Next Person"
    assert_select "#hq-stage a", text: "Begin On-Site Registration"

    # When nothing is outstanding, off_site right after check-out says "Nothing is left to do.".
    PersonMessage.where(person_id: @subject.id).destroy_all
    PersonAsset.where(asset_id: event_radio.id).delete_all
    get hq_shift_manage_path(@subject, from: :site, said: "leaving")
    assert_response :success
    assert_select "#hq-stage", text: /Nothing is left to do\./
    assert_select "#hq-stage", text: /Still open:/, count: 0
  end

  test "warn_no_shift_started data attribute is true only with an imminent shift while off duty and able to start" do
    dirt = Position.create!(title: "HQ Dirt", active: true, no_training_required: true)
    PersonPosition.create!(person_id: @subject.id, position_id: dirt.id)
    slot = Slot.create!(position_id: dirt.id, begins: 30.minutes.from_now,
                        ends: 6.hours.from_now, description: "Swing",
                        timezone: "America/Phoenix", max: 10, active: true)
    PersonSlot.create!(person_id: @subject.id, slot_id: slot.id)

    get hq_shift_manage_path(@subject)
    assert_select "div[data-controller='hq-shift'][data-hq-shift-warn-no-shift-started-value='true']"

    get hq_shift_manage_path(@subject, said: "leaving")
    assert_select "div[data-controller='hq-shift'][data-hq-shift-warn-no-shift-started-value='false']"

    PersonSlot.where(person_id: @subject.id).delete_all
    get hq_shift_manage_path(@subject)
    assert_select "div[data-controller='hq-shift'][data-hq-shift-warn-no-shift-started-value='false']"
  end

  # --- Pogs actions ---------------------------------------------------------

  test "creating a pog stamps the issuer, links the ended shift entry, and redirects with from=pogs" do
    entry = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED)

    assert_difference -> { PersonPog.count } do
      post hq_shift_manage_pogs_path(@subject),
           params: { person_pog: { pog: PersonPog::POG_MEAL, notes: "After the swing shift",
                                   timesheet_id: entry.id } }
    end

    assert_redirected_to hq_shift_manage_path(@subject, from: "pogs")
    assert_equal "Meal Pog recorded.", flash[:success]
    pog = PersonPog.order(:id).last
    assert_equal @subject.id, pog.person_id
    assert_equal @viewer.id, pog.issued_by_id
    assert_equal PersonPog::STATUS_ISSUED, pog.status
    assert_equal entry.id, pog.timesheet_id
  end

  test "pog history names a deleted issuer instead of failing" do
    missing_id = Person.maximum(:id) + 1000
    PersonPog.new(person_id: @subject.id, issued_by_id: missing_id, pog: PersonPog::POG_MEAL,
                  issued_at: 1.hour.ago, created_at: 1.hour.ago).save!(validate: false)

    get hq_shift_manage_path(@subject, task: :pogs, form: "pogs")

    assert_response :success
    assert_select "#hq-stage", text: /by Deleted ##{missing_id}/
  end

  test "cancelling a pog requires a reason and redirects to the pog history on success" do
    pog = PersonPog.create!(person_id: @subject.id, issued_by_id: @viewer.id,
                            pog: PersonPog::POG_MEAL)

    patch hq_shift_manage_update_pog_path(@subject, pog.id),
          params: { pog_op: "cancel", person_pog: { notes: "" } }

    assert_response :unprocessable_entity
    assert_equal PersonPog::STATUS_ISSUED, pog.reload.status

    patch hq_shift_manage_update_pog_path(@subject, pog.id),
          params: { pog_op: "cancel", person_pog: { notes: "Issued by accident" } }

    assert_redirected_to hq_shift_manage_path(@subject, task: "pogs", form: "pogs")
    assert_equal "Meal Pog cancelled.", flash[:success]
    pog.reload
    assert_equal PersonPog::STATUS_CANCELLED, pog.status
    assert_equal "Issued by accident", pog.notes
  end

  test "only an issued half meal pog can be redeemed" do
    full = PersonPog.create!(person_id: @subject.id, issued_by_id: @viewer.id,
                             pog: PersonPog::POG_MEAL)

    patch hq_shift_manage_update_pog_path(@subject, full.id), params: { pog_op: "redeem" }

    assert_redirected_to hq_shift_manage_path(@subject, task: "pogs", form: "pogs")
    assert_equal PersonPog::STATUS_ISSUED, full.reload.status

    half = PersonPog.create!(person_id: @subject.id, issued_by_id: @viewer.id,
                             pog: PersonPog::POG_HALF_MEAL)

    patch hq_shift_manage_update_pog_path(@subject, half.id), params: { pog_op: "redeem" }

    assert_redirected_to hq_shift_manage_path(@subject, task: "pogs", form: "pogs")
    assert_equal "1/2 Meal Pog redeemed.", flash[:success]
    assert_equal PersonPog::STATUS_REDEEMED, half.reload.status
  end

  test "updating a pog note redirects back to the pog history" do
    pog = PersonPog.create!(person_id: @subject.id, issued_by_id: @viewer.id, pog: PersonPog::POG_MEAL)

    patch hq_shift_manage_update_pog_path(@subject, pog.id),
          params: { person_pog: { notes: "Updated reason" } }

    assert_redirected_to hq_shift_manage_path(@subject, task: "pogs", form: "pogs")
    assert_equal "Pog note saved.", flash[:success]
    assert_equal "Updated reason", pog.reload.notes
  end

  test "a half meal pog can be issued while the setting is enabled" do
    Setting.find_or_create_by(name: Setting::MEAL_HALF_POG_ENABLED).update!(value: "true")
    Rails.cache.clear

    get hq_shift_manage_new_pog_path(@subject, pog: PersonPog::POG_HALF_MEAL)
    assert_response :success

    assert_difference "PersonPog.count", 1 do
      post hq_shift_manage_pogs_path(@subject),
           params: { person_pog: { pog: PersonPog::POG_HALF_MEAL, notes: "" } }
    end

    assert_redirected_to hq_shift_manage_path(@subject, from: "pogs")
    assert_equal PersonPog::POG_HALF_MEAL, PersonPog.order(:id).last.pog
  end

  test "a half meal pog is refused while the setting is disabled" do
    Setting.find_or_create_by(name: Setting::MEAL_HALF_POG_ENABLED).update!(value: "false")
    Rails.cache.clear

    assert_no_difference "PersonPog.count" do
      post hq_shift_manage_pogs_path(@subject),
           params: { person_pog: { pog: PersonPog::POG_HALF_MEAL, notes: "" } }
    end

    assert_redirected_to hq_shift_manage_path(@subject, from: "pogs")
    assert_equal "That pog type is not available right now. " \
                 "Reload the page and pick a pog button again.", flash[:error]
  end

  test "a non-hash person_pog param is refused like an empty one rather than raising" do
    assert_no_difference "PersonPog.count" do
      post hq_shift_manage_pogs_path(@subject), params: { person_pog: "x" }
    end
    assert_redirected_to hq_shift_manage_path(@subject, from: "pogs")

    pog = PersonPog.create!(person_id: @subject.id, issued_by_id: @viewer.id, pog: PersonPog::POG_MEAL)

    patch hq_shift_manage_update_pog_path(@subject, pog.id), params: { person_pog: "x" }
    assert_response :unprocessable_entity

    patch hq_shift_manage_update_pog_path(@subject, pog.id), params: { pog_op: "cancel", person_pog: "x" }
    assert_response :unprocessable_entity
    assert_equal PersonPog::STATUS_ISSUED, pog.reload.status
  end

  # --- Missing timesheet request -------------------------------------------

  test "a missing timesheet request is created, stamped with the requester, and redirects with from=review" do
    assert_difference "TimesheetMissing.count", 1 do
      post hq_shift_manage_missing_request_path(@subject), params: {
        timesheet_missing: {
          position_id: positions(:khaki_supervisor).id,
          on_duty: "2026-08-28 10:00:00", off_duty: "2026-08-28 16:00:00",
          additional_notes: "Forgot to sign in"
        }
      }
    end

    assert_redirected_to hq_shift_manage_path(@subject, from: "review")
    entry = TimesheetMissing.order(:id).last
    assert_equal @subject.id, entry.person_id
    assert_equal @viewer.id, entry.create_person_id
    assert_equal TimesheetMissing::STATUS_PENDING, entry.review_status
  end

  test "an invalid missing timesheet request re-renders the dialog" do
    assert_no_difference "TimesheetMissing.count" do
      post hq_shift_manage_missing_request_path(@subject), params: {
        timesheet_missing: {
          position_id: positions(:khaki_supervisor).id,
          on_duty: "2026-08-28 16:00:00", off_duty: "2026-08-28 10:00:00"
        }
      }
    end

    assert_response :unprocessable_entity
    assert_match "modal", response.body
  end

  # --- Mark off site --------------------------------------------------------

  test "mark off site explicitly clears the flag and redirects with from=site" do
    assert_difference -> { PersonOnSite.where(person_id: @subject.id).count }, 1 do
      post hq_shift_manage_off_site_path(@subject)
    end

    assert_redirected_to hq_shift_manage_path(@subject, from: "site")
    assert_equal "#{@subject.callsign} is now marked off site.", flash[:success]
    assert_not @subject.reload.on_site
    row = PersonOnSite.where(person_id: @subject.id).last
    assert_equal PersonOnSite::OFF_SITE, row.action
    assert_equal @viewer.id, row.creator_person_id
  end

  # --- Asset actions (task=gear / from=gear per check-in duty state) --------

  test "checkout rejects an entity-assigned asset even with force" do
    asset = Asset.new(barcode: "HQENTITY1", type: Asset::TYPE_RADIO, year: 2026,
                      entity_assignment: "OSS Ops")
    asset.save!(validate: false)

    assert_no_difference -> { PersonAsset.count } do
      post hq_shift_manage_assets_path(@subject),
           params: { person_asset: { barcode: "HQENTITY1", force: "1" } }
    end

    assert_redirected_to hq_shift_manage_path(@subject, task: "gear")
    assert_match(/assigned to OSS Ops/, flash[:error])
  end

  test "checking out stays on task=gear (keeping form=scan), and checking in returns from=gear off duty or task=gear on duty" do
    asset = Asset.create!(barcode: "HQRADIO1", type: Asset::TYPE_RADIO, year: Current.year,
                          shift_only: true)
    scan_referer = "http://www.example.com#{hq_shift_manage_path(@subject)}?task=gear&form=scan&said=leaving"

    assert_difference -> { PersonAsset.count }, 1 do
      post hq_shift_manage_assets_path(@subject),
           params: { person_asset: { barcode: "HQRADIO1" } },
           headers: { "HTTP_REFERER" => scan_referer }
    end

    assert_redirected_to hq_shift_manage_path(@subject, task: "gear", form: "scan", said: "leaving")
    person_asset = PersonAsset.order(:id).last
    assert_equal asset.id, person_asset.asset_id

    # Off duty check-in returns from=gear so collecting advances automatically.
    patch hq_shift_manage_asset_check_in_path(@subject, person_asset)

    assert_redirected_to hq_shift_manage_path(@subject, from: "gear")
    assert_not_nil person_asset.reload.checked_in

    # On duty check-in stays on task=gear for swapping a broken radio.
    create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED, on_duty: 20.minutes.ago, off_duty: nil)
    second_pa = PersonAsset.create!(person_id: @subject.id, asset_id: asset.id, checked_out: 10.minutes.ago)
    patch hq_shift_manage_asset_check_in_path(@subject, second_pa)
    assert_redirected_to hq_shift_manage_path(@subject, task: "gear")
    assert_not_nil second_pa.reload.checked_in
  end

  test "updating an asset attachment redirects to task=gear and keeps form=scan only from same-page referer" do
    person_asset = issue_event_radio!

    patch hq_shift_manage_asset_update_attachment_path(@subject, person_asset),
          params: { person_asset: { attachment_id: "" } }

    assert_redirected_to hq_shift_manage_path(@subject, task: "gear")
    assert_equal "Attachment updated.", flash[:success]

    patch hq_shift_manage_asset_update_attachment_path(@subject, person_asset),
          params: { person_asset: { attachment_id: "" } },
          headers: { "HTTP_REFERER" => "http://www.example.com#{hq_shift_manage_path(@subject)}?form=scan" }
    assert_redirected_to hq_shift_manage_path(@subject, task: "gear", form: "scan")

    patch hq_shift_manage_asset_update_attachment_path(@subject, person_asset),
          params: { person_asset: { attachment_id: "" } },
          headers: { "HTTP_REFERER" => "https://evil.example#{hq_shift_manage_path(@subject)}?form=scan" }
    assert_redirected_to hq_shift_manage_path(@subject, task: "gear")
  end

  test "unknown barcode redirects to task=gear and sets error flash" do
    post hq_shift_manage_assets_path(@subject),
         params: { person_asset: { barcode: "NOSUCHBARCODE" } }

    assert_redirected_to hq_shift_manage_path(@subject, task: "gear")
    assert_match(/was not found/, flash[:error])
  end

  # --- Shift actions & state derived from the database ----------------------

  test "start, end, resume, update_position, split, and delete_mistake redirect with from=shift" do
    pos = Position.create!(title: "HQ Dirt", active: true, no_training_required: true)
    other_pos = Position.create!(title: "HQ Tech Ops", active: true, no_training_required: true)
    PersonPosition.create!(person_id: @subject.id, position_id: pos.id)
    PersonPosition.create!(person_id: @subject.id, position_id: other_pos.id)

    post hq_shift_manage_shift_start_path(@subject), params: { position_id: pos.id }
    assert_redirected_to hq_shift_manage_path(@subject, from: "shift")
    entry = Timesheet.find_person_on_duty(@subject.id)
    assert entry

    patch hq_shift_manage_shift_position_path(@subject), params: { entry_id: entry.id, position_id: other_pos.id }
    assert_redirected_to hq_shift_manage_path(@subject, from: "shift")
    assert_equal other_pos.id, entry.reload.position_id

    entry.update_columns(on_duty: 2.hours.ago)
    post hq_shift_manage_shift_end_path(@subject), params: { entry_id: entry.id }
    assert_redirected_to hq_shift_manage_path(@subject, from: "shift")
    assert_not_nil entry.reload.off_duty

    post hq_shift_manage_shift_resignin_path(@subject), params: { entry_id: entry.id }
    assert_redirected_to hq_shift_manage_path(@subject, from: "shift", said: "resumed")
    assert_nil entry.reload.off_duty

    delete hq_shift_manage_shift_entry_path(@subject), params: { entry_id: entry.id }
    assert_redirected_to hq_shift_manage_path(@subject, from: "shift")
    assert_nil Timesheet.find_by(id: entry.id)
  end

  test "said=leaving survives a refused start, is cleared after a split, and resume keeps only resumed and no_radio" do
    pos = Position.create!(title: "HQ Dirt", active: true, no_training_required: true)
    other_pos = Position.create!(title: "HQ Tech Ops", active: true, no_training_required: true)
    PersonPosition.create!(person_id: @subject.id, position_id: pos.id)
    PersonPosition.create!(person_id: @subject.id, position_id: other_pos.id)
    leaving_referer = "http://www.example.com#{hq_shift_manage_path(@subject)}?said=leaving"

    # Refused start (already on duty) keeps said=leaving.
    on_duty = create_timesheet!(position: pos, review_status: Timesheet::STATUS_VERIFIED,
                                on_duty: 2.hours.ago, off_duty: nil)
    post hq_shift_manage_shift_start_path(@subject),
         params: { position_id: pos.id }, headers: { "HTTP_REFERER" => leaving_referer }
    assert_redirected_to hq_shift_manage_path(@subject, from: "shift", said: "leaving")

    # Successful split drops said=leaving.
    post hq_shift_manage_shift_split_path(@subject),
         params: { entry_id: on_duty.id, position_id: other_pos.id },
         headers: { "HTTP_REFERER" => leaving_referer }
    assert_redirected_to hq_shift_manage_path(@subject, from: "shift")

    # Resume keeps no_radio and sets resumed, dropping leaving.
    split_entry = Timesheet.find_person_on_duty(@subject.id)
    split_entry.update_columns(off_duty: 2.minutes.ago)
    no_radio_leaving = "http://www.example.com#{hq_shift_manage_path(@subject)}?said=no_radio,leaving"
    post hq_shift_manage_shift_resignin_path(@subject),
         params: { entry_id: split_entry.id }, headers: { "HTTP_REFERER" => no_radio_leaving }
    assert_redirected_to hq_shift_manage_path(@subject, from: "shift", said: "resumed,no_radio")
  end

  test "a refused start or end redirects with from=shift" do
    position = positions(:khaki_supervisor)
    PersonPosition.find_or_create_by!(person_id: @subject.id, position_id: position.id)
    create_timesheet!(review_status: Timesheet::STATUS_VERIFIED, off_duty: nil)

    post hq_shift_manage_shift_start_path(@subject), params: { position_id: position.id }
    assert_redirected_to hq_shift_manage_path(@subject, from: "shift")
    assert_equal "#{@subject.callsign} is already on duty.", flash[:error]

    Timesheet.where(person_id: @subject.id).delete_all
    post hq_shift_manage_shift_end_path(@subject)
    assert_redirected_to hq_shift_manage_path(@subject, from: "shift")
    assert_equal "#{@subject.callsign} is not on duty.", flash[:error]
  end

  test "on duty at HQ shows Split Shift, splitting succeeds via inline form, and the page offers Confirm and Resume" do
    first_pos = Position.create!(title: "HQ Dirt", active: true, no_training_required: true)
    second_pos = Position.create!(title: "HQ Tech Ops", active: true, no_training_required: true)
    PersonPosition.create!(person_id: @subject.id, position_id: first_pos.id)
    PersonPosition.create!(person_id: @subject.id, position_id: second_pos.id)
    first = create_timesheet!(position: first_pos, review_status: Timesheet::STATUS_UNVERIFIED,
                              on_duty: 2.hours.ago, off_duty: nil)

    get hq_shift_manage_path(@subject)
    assert_response :success
    assert_select "#hq-stage", text: /Are you finished with your HQ Dirt shift\?/
    assert_select "#hq-stage .btn-primary", count: 1, text: "End Shift"
    assert_select "#hq-stage a", text: "Split Shift"
    assert_select "#hq-stage a", text: /Resume /, count: 0

    get hq_shift_manage_path(@subject, task: :shift, form: "split")
    assert_response :success
    assert_select "#hq-stage", text: /Which position are you going to\?/
    assert_select "#hq-stage .btn-primary", count: 1

    post hq_shift_manage_shift_split_path(@subject),
         params: { entry_id: first.id, position_id: second_pos.id }
    assert_redirected_to hq_shift_manage_path(@subject, from: "shift")

    second = Timesheet.find_person_on_duty(@subject.id)
    assert_equal second_pos.id, second.position_id
    assert_equal first.id, second.previous_timesheet_id
    assert_not_nil first.reload.off_duty

    follow_redirect!
    assert_select "nav a[data-task='shift'][aria-current='true']", text: /Confirm HQ Dirt/
    assert_select "#hq-stage", text: /Is that right\?/
    assert_select "#hq-stage h3", text: "Current Shift"
    assert_select "#hq-stage .btn-primary", count: 1, text: "Yes, Mark Correct"
    assert_select "#hq-stage a[data-turbo-confirm*='new HQ Dirt shift'][data-turbo-confirm*='>Resume Shift<']",
                  text: "Resume Shift"
    assert_select "div[data-controller='hq-shift'][data-hq-shift-warn-no-shift-started-value='false']"

    # After confirming the split's first half, on_duty puts Resume in the stage body with datetime_format.
    first.update_columns(review_status: Timesheet::STATUS_VERIFIED)
    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "#hq-stage-body-shift", text: /Before this: HQ Dirt, until Sun Aug 30 @ /
    assert_select "#hq-stage-body-shift a[data-turbo-confirm*='>Resume HQ Dirt<']", text: "Resume HQ Dirt"
    assert_select "#hq-stage > div:last-child a", text: /Resume/, count: 0
  end

  test "a refused split redirects with from=shift" do
    post hq_shift_manage_shift_split_path(@subject),
         params: { position_id: positions(:khaki_supervisor).id }

    assert_redirected_to hq_shift_manage_path(@subject, from: "shift")
    assert_equal "#{@subject.callsign} is not on duty.", flash[:error]
  end

  test "a suspended person cannot split a running shift or start a new one at HQ" do
    first_pos = Position.create!(title: "HQ Dirt", active: true, no_training_required: true)
    second_pos = Position.create!(title: "HQ Tech Ops", active: true, no_training_required: true)
    PersonPosition.create!(person_id: @subject.id, position_id: first_pos.id)
    PersonPosition.create!(person_id: @subject.id, position_id: second_pos.id)
    on_duty = create_timesheet!(position: first_pos, review_status: Timesheet::STATUS_UNVERIFIED,
                                on_duty: 2.hours.ago, off_duty: nil)
    @subject.update_columns(status: Person::SUSPENDED)
    expected = "#{@subject.callsign} cannot start a shift while their account status is suspended."

    # Split Shift link is hidden on the on_duty panel when !can_work?.
    get hq_shift_manage_path(@subject)
    assert_response :success
    assert_select "#hq-stage a", text: "Split Shift", count: 0

    assert_no_difference "Timesheet.count" do
      post hq_shift_manage_shift_split_path(@subject),
           params: { entry_id: on_duty.id, position_id: second_pos.id }
    end
    assert_redirected_to hq_shift_manage_path(@subject, from: "shift")
    assert_equal expected, flash[:error]
    assert_nil on_duty.reload.off_duty

    on_duty.update_columns(off_duty: Current.time)
    assert_no_difference "Timesheet.count" do
      post hq_shift_manage_shift_start_path(@subject), params: { position_id: second_pos.id }
    end
    assert_redirected_to hq_shift_manage_path(@subject, from: "shift")
    assert_equal expected, flash[:error]
    assert_nil Timesheet.find_person_on_duty(@subject.id)
  end

  test "a shift started 59 minutes ago is done on the rail, and one started 61 minutes ago offers End" do
    entry = create_timesheet!(review_status: Timesheet::STATUS_VERIFIED,
                              on_duty: 59.minutes.ago, off_duty: nil)

    get hq_shift_manage_path(@subject)
    assert_response :success
    assert_select "nav a[data-task='shift']", text: /started at 11:01/
    assert_select "nav a[data-task='gear'][aria-current='true']"
    assert_select "div[data-controller='hq-shift'][data-hq-shift-warn-no-shift-started-value='false']"

    entry.update_columns(on_duty: 61.minutes.ago)

    get hq_shift_manage_path(@subject)
    assert_response :success
    assert_select "nav a[data-task='shift'][aria-current='true']", text: /On Khaki Supervisor, 1 hour 1 min/
    assert_select "div[data-controller='hq-shift'][data-hq-shift-warn-no-shift-started-value='false']"
  end

  test "a shift ended 59 minutes ago links a new pog, and one ended 61 minutes ago does not" do
    entry = create_timesheet!(review_status: Timesheet::STATUS_VERIFIED,
                              on_duty: 4.hours.ago, off_duty: 59.minutes.ago)

    get hq_shift_manage_path(@subject)
    assert_response :success
    assert_select "nav a[data-task='shift']", text: /Khaki Supervisor, 3 hours 1 min/
    assert_select "div[data-controller='hq-shift'][data-hq-shift-warn-no-shift-started-value='false']"

    get hq_shift_manage_new_pog_path(@subject, pog: PersonPog::POG_MEAL)
    assert_response :success
    assert_match(/name="person_pog\[timesheet_id\]"/, response.body)
    assert_match(/value="#{entry.id}"/, response.body)

    entry.update_column(:off_duty, 61.minutes.ago)

    get hq_shift_manage_path(@subject)
    assert_response :success
    assert_select "nav a[data-task='shift']", text: /Ask which position/
    assert_select "div[data-controller='hq-shift'][data-hq-shift-warn-no-shift-started-value='false']"

    get hq_shift_manage_new_pog_path(@subject, pog: PersonPog::POG_MEAL)
    assert_response :success
    assert_no_match(/person_pog\[timesheet_id\]/, response.body)
  end

  test "pog dialog links on-duty entry past an hour or after a split, otherwise the recently ended entry" do
    ended = create_timesheet!(review_status: Timesheet::STATUS_VERIFIED,
                              on_duty: 3.hours.ago, off_duty: 10.minutes.ago)
    fresh_on_duty = create_timesheet!(position: positions(:ood_position),
                                      review_status: Timesheet::STATUS_VERIFIED,
                                      on_duty: 10.minutes.ago, off_duty: nil)

    # Just started a fresh shift (not a split): links the shift that just ended.
    get hq_shift_manage_new_pog_path(@subject, pog: PersonPog::POG_MEAL)
    assert_response :success
    assert_match(/name="person_pog\[timesheet_id\]"/, response.body)
    assert_match(/value="#{ended.id}"/, response.body)

    # Continuing a split: links the on-duty entry.
    fresh_on_duty.update_columns(previous_timesheet_id: ended.id)
    get hq_shift_manage_new_pog_path(@subject, pog: PersonPog::POG_MEAL)
    assert_response :success
    assert_match(/value="#{fresh_on_duty.id}"/, response.body)

    # Over an hour on duty (not a split): links the on-duty entry.
    fresh_on_duty.update_columns(previous_timesheet_id: nil, on_duty: 2.hours.ago)
    get hq_shift_manage_new_pog_path(@subject, pog: PersonPog::POG_MEAL)
    assert_response :success
    assert_match(/value="#{fresh_on_duty.id}"/, response.body)
  end

  test "another person's entry ended a minute ago changes nothing and old ctx params are ignored" do
    other = Timesheet.new(person_id: @viewer.id, position_id: positions(:khaki_supervisor).id,
                          on_duty: 2.hours.ago, off_duty: 1.minute.ago,
                          review_status: Timesheet::STATUS_VERIFIED)
    other.save!(validate: false)

    get hq_shift_manage_path(@subject, ctx_shift: "ended", ctx_entry: other.id)
    assert_response :success
    assert_select "nav a[data-task='shift'][aria-current='true']", text: /Ask which position/
    assert_select "div[data-controller='hq-shift'][data-hq-shift-warn-no-shift-started-value='false']"
    assert_no_match(/ctx_/, response.body)
  end

  test "split radio tasks ask to check out only when missing a radio, respect Burn Perimeter, and collect over-limit event radios" do
    PersonAgreement.create!(person_id: @subject.id, year: Current.year,
                            agreement_tag: Document::RADIO_CHECKOUT_AGREEMENT_TAG)
    first = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED,
                              on_duty: 2.hours.ago, off_duty: 30.minutes.ago)
    second = create_timesheet!(position: positions(:ood_position),
                               review_status: Timesheet::STATUS_UNVERIFIED,
                               on_duty: 30.minutes.ago, off_duty: nil)
    second.update_column(:previous_timesheet_id, first.id)
    first.update_column(:next_timesheet_id, second.id)

    # Holding no radio: Give 1 shift radio.
    get hq_shift_manage_path(@subject)
    assert_response :success
    assert_select "nav a[data-task='gear']", text: /Give 1 shift radio/

    # Holding a shift radio: keeps it in hand.
    shift_radio = Asset.create!(barcode: "HQSPLIT1", type: Asset::TYPE_RADIO,
                                year: Current.year, shift_only: true)
    person_asset = PersonAsset.create!(person_id: @subject.id, asset_id: shift_radio.id,
                                       checked_out: Current.time)
    get hq_shift_manage_path(@subject)
    assert_response :success
    assert_select "nav a[data-task='gear']", text: /keeps radio HQSPLIT1/

    # Split into Burn Perimeter with no radio: May not need a radio.
    person_asset.update!(checked_in: Current.time)
    burn_perimeter = Position.find_or_create_by!(id: Position::BURN_PERIMETER) do |position|
      position.title = "Burn Perimeter"
      position.active = true
    end
    second.update_column(:position_id, burn_perimeter.id)

    get hq_shift_manage_path(@subject)
    assert_response :success
    assert_select "nav a[data-task='gear']", text: /May not need a radio/

    # Holding event radios above the limit prompts to collect.
    issue_event_radio!(barcode: "HQSPLIT_EV1")
    issue_event_radio!(barcode: "HQSPLIT_EV2")

    get hq_shift_manage_path(@subject)
    assert_response :success
    assert_select "nav a[data-task='gear']", text: /Collect 2 items/
  end

  test "ending a very short shift asks first and leaves it running" do
    entry = create_timesheet!(review_status: Timesheet::STATUS_VERIFIED,
                              on_duty: 5.minutes.ago, off_duty: nil)

    post hq_shift_manage_shift_end_path(@subject), params: { entry_id: entry.id }

    assert_response :success
    assert_match "shift-too-short-modal", response.body
    assert_nil entry.reload.off_duty
  end

  test "confirm and review panels show base-size time warnings, start panel shows just-ended status, and start_pick shows unscheduled copy" do
    # Too-long ended entry (slot is 4h, entry is 7h) shows base-size warning badge on _confirm and _review.
    short_slot = Slot.create!(position_id: positions(:khaki_supervisor).id,
                              begins: 7.hours.ago, ends: 3.hours.ago,
                              description: "Morning", timezone: "America/Phoenix", max: 10, active: true)
    too_long = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED,
                                 on_duty: 7.hours.ago, off_duty: 5.minutes.ago)
    too_long.update_column(:slot_id, short_slot.id)
    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "#hq-stage .badge.text-base", text: /Entry might be too long at 6 hours 55 mins\./
    assert_select "#hq-stage .badge.text-base", text: /Entry times are outside the scheduled times\./

    past_slot = Slot.create!(position_id: positions(:khaki_supervisor).id,
                             begins: 2.days.ago - 7.hours, ends: 2.days.ago - 3.hours,
                             description: "Past", timezone: "America/Phoenix", max: 10, active: true)
    past_long = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED,
                                  on_duty: 2.days.ago - 7.hours, off_duty: 2.days.ago)
    past_long.update_column(:slot_id, past_slot.id)
    get hq_shift_manage_path(@subject, task: :review)
    assert_response :success
    assert_select "#hq-stage .badge.text-base", text: /Entry might be too long at 7 hours 0 mins\./
    past_long.delete

    # _start with an ended_entry shows Just ended, Resume Shift, Verified/Un-Verify, and Correction sent.
    dirt = Position.create!(title: "HQ Dirt", active: true, no_training_required: true)
    PersonPosition.create!(person_id: @subject.id, position_id: dirt.id)
    slot = Slot.create!(position_id: dirt.id, begins: 30.minutes.from_now,
                        ends: 6.hours.from_now, description: "Swing",
                        timezone: "America/Phoenix", max: 10, active: true)
    PersonSlot.create!(person_id: @subject.id, slot_id: slot.id)
    too_long.update_columns(on_duty: 6.hours.ago - 5.minutes, off_duty: 5.minutes.ago,
                            review_status: Timesheet::STATUS_VERIFIED)

    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "#hq-stage", text: /Just ended: Khaki Supervisor, 6 hours 0 mins\./
    assert_select "#hq-stage a", text: "Resume Shift"
    assert_select "#hq-stage", text: /Marked correct\./
    assert_select "#hq-stage a", text: "Un-Verify Entry"

    # Pending correction with desired_on_duty names the requested start; without it says "Correction sent.".
    desired_start = Time.zone.local(2026, 8, 30, 5, 30, 0)
    too_long.update_columns(review_status: Timesheet::STATUS_PENDING, desired_on_duty: desired_start)
    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "#hq-stage", text: /Correction sent: started Sun Aug 30 @ 05:30\./

    too_long.update_columns(desired_on_duty: nil)
    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "#hq-stage", text: /Correction sent\./
    assert_select "#hq-stage", text: /Correction sent: started/, count: 0

    # _ended wraps Start Another Shift in .button-row.
    PersonSlot.where(person_id: @subject.id).delete_all
    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "#hq-stage .button-row a", text: "Start Another Shift"

    # _start_pick without an imminent sign-up includes the unscheduled guidance.
    too_long.delete
    get hq_shift_manage_path(@subject, task: :shift)
    assert_response :success
    assert_select "#hq-stage", text: /No sign-up starts in the next 60 minutes\. An unscheduled shift is fine\. If in doubt, ask the HQ Short or Lead\./
  end

  test "pog panels handle partial No Pog Needed, 5h 40m close-to-6-hours wording, short-shift half pog line, and modal guideline ids" do
    Setting.find_or_create_by(name: Setting::MEAL_HALF_POG_ENABLED).update!(value: "true")
    Rails.cache.clear
    Bmid.where(person_id: @subject.id).delete_all
    Provision.where(person_id: @subject.id).delete_all

    # 10h 15m shift with 1 pog given and said=no_pog shows done face with partial wording.
    ended = create_timesheet!(review_status: Timesheet::STATUS_VERIFIED,
                              on_duty: 10.hours.ago - 15.minutes, off_duty: 5.minutes.ago)
    PersonPog.create!(person_id: @subject.id, issued_by_id: @viewer.id,
                      pog: PersonPog::POG_MEAL, timesheet_id: ended.id)
    get hq_shift_manage_path(@subject, task: :pogs, said: "no_pog")
    assert_response :success
    assert_select "#hq-stage", text: /#{Regexp.escape(@subject.callsign)} has 1 meal pog for this shift\. No more needed\./
    assert_select "#hq-stage .btn-primary", text: "Record Meal Pog", count: 0

    # 5h 40m shift shows "That is close to the 6 hours for one pog." on both _pog and _meal_pass.
    PersonPog.where(person_id: @subject.id).delete_all
    ended.update_columns(on_duty: 5.hours.ago - 45.minutes, off_duty: 5.minutes.ago)
    get hq_shift_manage_path(@subject, task: :pogs)
    assert_response :success
    assert_select "#hq-stage", text: /5 hours 40 mins on duty\. That is close to the 6 hours for one pog\./
    assert_select "#hq-stage [id='hq-pog-guideline-1']", count: 0
    assert_select "[id='hq-pog-guideline-1']", count: 1

    # Pog modal uses its own guideline id prefix so ids never collide with the page's slide-out.
    get hq_shift_manage_new_pog_path(@subject, pog: PersonPog::POG_MEAL)
    assert_response :success
    assert_match 'id="hq-pog-modal-guideline-1"', response.body
    assert_no_match(/id="hq-pog-guideline-1"/, response.body)

    # Meal pass at 5h 40m uses the same partial wording.
    Provision.create!(person: @subject, type: Provision::MEALS, status: Provision::AVAILABLE,
                      pre_event_meals: true, event_week_meals: true, post_event_meals: true,
                      source_year: Current.year, expires_on: Date.new(Current.year, 12, 31))
    get hq_shift_manage_path(@subject, task: :pogs)
    assert_response :success
    assert_select "#hq-stage", text: /5 hours 40 mins on duty\. That is close to the 6 hours for one pog\./

    # Short shift (3 hours) with half_pog_enabled mentions 1/2 Meal Pog on _no_pog.
    Provision.where(person_id: @subject.id).delete_all
    ended.update_columns(on_duty: 3.hours.ago - 5.minutes, off_duty: 5.minutes.ago)
    get hq_shift_manage_path(@subject, task: :pogs)
    assert_response :success
    assert_select "#hq-stage", text: /A 1\/2 Meal Pog is available for a shift shorter than 6 hours\./
  end

  test "gear panels share radio authorization, format gear_row details and duration badges, and apply tap-target-link" do
    PersonAgreement.create!(person_id: @subject.id, year: Current.year,
                            agreement_tag: Document::RADIO_CHECKOUT_AGREEMENT_TAG)
    Setting.find_or_create_by(name: Setting::RADIO_INFO_AVAILABLE).update!(value: "true")
    Rails.cache.clear
    Provision.create!(person: @subject, type: Provision::RADIO_SHIFT, status: Provision::AVAILABLE,
                      source_year: Current.year)

    # _give omits "None is checked out." and _gear_out shows authorization until the shift ends.
    get hq_shift_manage_path(@subject, task: :gear)
    assert_response :success
    assert_select "#hq-stage", text: /None is checked out\./, count: 0

    group = AssetGroup.create!(type: Asset::TYPE_RADIO, title: "Ranger Radios", active: true)
    attachment = AssetAttachment.create!(id: (AssetAttachment.maximum(:id) || 0) + 1,
                                         parent_type: AssetAttachment::RADIO,
                                         description: "Speaker Mic")
    radio = Asset.create!(barcode: "1142", type: Asset::TYPE_RADIO, year: Current.year,
                          shift_only: true, description: "Motorola XPR", asset_group_id: group.id)
    key = Asset.create!(barcode: "77", type: Asset::TYPE_KEY, year: Current.year,
                        shift_only: false, description: "Depot Key")
    on_duty = create_timesheet!(review_status: Timesheet::STATUS_UNVERIFIED, on_duty: 5.minutes.ago, off_duty: nil)
    PersonAsset.create!(person_id: @subject.id, asset_id: radio.id, attachment_id: attachment.id,
                        checked_out: Time.zone.local(2026, 8, 30, 11, 55, 0))
    PersonAsset.create!(person_id: @subject.id, asset_id: key.id,
                        checked_out: Time.zone.local(2026, 8, 30, 11, 56, 0))
    # Add a second shift radio so _gear_out renders (both granted radios out).
    radio2 = Asset.create!(barcode: "1143", type: Asset::TYPE_RADIO, year: Current.year, shift_only: true)
    PersonAsset.create!(person_id: @subject.id, asset_id: radio2.id, checked_out: 4.minutes.ago)

    get hq_shift_manage_path(@subject, task: :gear)
    assert_response :success
    assert_select "#hq-stage li", text: "1 additional shift radio"
    assert_select "#hq-stage", text: /Out since Sun Aug 30 @ 11:55 · Motorola XPR · Ranger Radios · Speaker Mic/
    assert_select "#hq-stage .badge", text: "Permanent"

    # _site_later's "Start Site Check-Out" has tap-target-link.
    get hq_shift_manage_path(@subject, task: :site)
    assert_response :success
    assert_select "#hq-stage a.tap-target-link", text: "Start Site Check-Out"

    # _collect's "Check out something else" has tap-target-link and _scan_form shows authorization.
    on_duty.update_columns(on_duty: 6.hours.ago, off_duty: 5.minutes.ago, review_status: Timesheet::STATUS_VERIFIED)
    get hq_shift_manage_path(@subject, task: :gear)
    assert_response :success
    assert_select "#hq-stage a.tap-target-link", text: "Check out something else"

    get hq_shift_manage_path(@subject, task: :gear, form: "scan")
    assert_response :success
    assert_select "#hq-stage li", text: "1 additional shift radio"

    # _gear_out hides authorization when an ended shift just finished or when leaving.
    PersonAsset.where(person_id: @subject.id).delete_all
    get hq_shift_manage_path(@subject, task: :gear, said: "no_radio")
    assert_response :success
    assert_select "#hq-stage li", text: "1 additional shift radio", count: 0
  end

  test "messages panel falls back to messages_none when another worker delivered the mail before render" do
    desk = HqShiftDesk.new(
      person: @subject, on_duty_entry: nil, ended_entry: nil, timesheets: [],
      slots: Scheduling::Query::StartingSlots.new, undelivered_count: 1,
      event_info: PersonEventInfo.find_for_person_year(@subject, Current.year),
      has_meal_pass: false, assets: [], returned_assets: [], pogs: []
    )
    html = ApplicationController.render(
      partial: "hq/shift_manage/panels/messages",
      locals: { desk:, task: desk.stage, person: @subject, done: nil, undelivered_threads: [] }
    )
    assert_match(/Nothing to deliver\./, html)
  end

  private

  def issue_event_radio!(barcode: "HQEVENT1")
    asset = Asset.create!(barcode:, type: Asset::TYPE_RADIO, year: Current.year,
                          shift_only: false)
    PersonAsset.create!(person_id: @subject.id, asset_id: asset.id, checked_out: Current.time)
  end

  def create_timesheet!(review_status:,
                        position: positions(:khaki_supervisor),
                        on_duty: Time.zone.local(2026, 8, 28, 10, 0, 0),
                        off_duty: Time.zone.local(2026, 8, 28, 16, 0, 0))
    entry = Timesheet.new(person_id: @subject.id, position_id: position.id,
                          on_duty:, off_duty:, review_status:)
    entry.save!(validate: false)
    entry
  end
end
