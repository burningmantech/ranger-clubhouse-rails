# frozen_string_literal: true

require "test_helper"

class Me::ShiftManageControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include ActiveSupport::Testing::TimeHelpers
  include TimesheetAdminTestHelper

  setup do
    travel_to Time.zone.local(2026, 8, 30, 12, 0, 0)
    Rails.cache.clear
    Current.reset

    @person = person(:active_ranger)

    # RoleManager only surfaces SHIFT_MANAGEMENT_SELF while the feature flag is on.
    Setting.find_or_create_by(name: Setting::SHIFT_MANAGEMENT_SELF_ENABLED).update!(value: "true")

    ensure_role(Role::ADMIN, "Admin")
    ensure_role(Role::SHIFT_MANAGEMENT_SELF, "Shift Management Self")
    ensure_role(Role::CAN_FORCE_SHIFT, "Force Shift Start")
    grant_role(@person, Role::SHIFT_MANAGEMENT_SELF)

    @position = Position.create!(title: "Sunrise Patrol", active: true, no_training_required: true)
    PersonPosition.create!(person_id: @person.id, position_id: @position.id)

    sign_in_as(@person)
  end

  teardown do
    Current.reset
    travel_back
    Rails.cache.clear
  end

  test "the page requires the shift management self permission" do
    sign_in_as(person(:ranger_with_custom_gender))

    get me_shift_manage_path

    assert_redirected_to me_root_path
  end

  test "off duty, the page offers the start shift picker" do
    get me_shift_manage_path

    assert_response :success
    assert_select "section", text: /Start a Shift/
    assert_select "option", text: "Sunrise Patrol"
  end

  test "on duty, the page shows the current shift with an end shift action" do
    start_shift!

    get me_shift_manage_path

    assert_response :success
    assert_select "#current-shift", text: /Sunrise Patrol/
    assert_select "a", text: /End Shift/
    assert_select "a", text: /Correct Position/
  end

  test "on duty, self-serve does not offer end shift with correction" do
    start_shift!

    get me_shift_manage_path

    assert_response :success
    # allow_correction_on_end? is false here: only the HQ Window's return path
    # carries ctx_correction, so the button would end the shift and silently
    # drop the correction.
    assert_select "a", text: /End Shift & Request Correction/, count: 0
  end

  test "start shift checks the person in and logs the check-in" do
    post me_shift_manage_start_path, params: { position_id: @position.id }

    assert_redirected_to me_shift_manage_path
    entry = Timesheet.find_person_on_duty(@person.id)
    assert entry
    assert_equal @position.id, entry.position_id
    assert TimesheetLog.where(timesheet_id: entry.id, action: TimesheetLog::SIGNON).exists?
  end

  test "a blocked start renders the blocker modal instead of checking in" do
    blocked = Position.create!(title: "Blocked Position", active: true, no_training_required: false)
    PersonPosition.create!(person_id: @person.id, position_id: blocked.id)

    post me_shift_manage_start_path, params: { position_id: blocked.id }

    assert_response :success
    assert_match "Check In Is Blocked", response.body
    assert_match "Refer the person to the HQ Lead", response.body
    assert_nil Timesheet.find_person_on_duty(@person.id)

    grant_role(@person, Role::CAN_FORCE_SHIFT)
    post me_shift_manage_start_path, params: { position_id: blocked.id }
    assert_match "All forced actions are logged", response.body

    post me_shift_manage_start_path,
         params: { position_id: blocked.id, force_sign_in: 1, signin_force_reason: "trainer confirmed" }
    assert_redirected_to me_shift_manage_path
    entry = Timesheet.find_person_on_duty(@person.id)
    assert entry.was_signin_forced
    assert_equal "trainer confirmed", entry.signin_force_reason
  end

  test "end shift signs the person off" do
    entry = start_shift!
    travel 6.hours

    post me_shift_manage_end_path, params: { entry_id: entry.id }

    assert_redirected_to me_shift_manage_path
    assert_equal Current.time, entry.reload.off_duty
    assert TimesheetLog.where(timesheet_id: entry.id, action: TimesheetLog::SIGNOFF).exists?
  end

  # FlashHash#delete returns the flash, not the value: testing its presence
  # opened the modal whenever the redirect carried a toast.
  test "an already-active person sees no restored-to-active modal after starting or ending a shift" do
    post me_shift_manage_start_path, params: { position_id: @position.id }
    follow_redirect!
    assert_select "dialog#shift-converted-modal", count: 0

    travel 6.hours
    post me_shift_manage_end_path
    follow_redirect!
    assert_select "dialog#shift-converted-modal", count: 0
    assert_equal Person::ACTIVE, @person.reload.status
  end

  test "ending a very short shift offers the too-short options first" do
    entry = start_shift!
    travel 5.minutes

    post me_shift_manage_end_path, params: { entry_id: entry.id }

    assert_response :success
    assert_match "might be too short", response.body
    assert_nil entry.reload.off_duty

    post me_shift_manage_end_path, params: { entry_id: entry.id, confirmed: 1 }
    assert_redirected_to me_shift_manage_path
    assert_equal Current.time, entry.reload.off_duty
  end

  test "a stale entry id is rejected" do
    entry = start_shift!

    post me_shift_manage_end_path, params: { entry_id: entry.id + 1 }

    assert_redirected_to me_shift_manage_path
    assert_match "changed since the page was loaded", flash[:error]
    assert_nil entry.reload.off_duty
  end

  test "the correct position flow renders the modal and updates the entry" do
    entry = start_shift!
    replacement = Position.create!(title: "Replacement Position", active: true, no_training_required: true)
    PersonPosition.create!(person_id: @person.id, position_id: replacement.id)

    get me_shift_manage_position_path
    assert_response :success
    assert_match "Correct Shift Position", response.body
    # The modal renders inside the "modal" turbo-frame; its form must escape
    # the frame or the success redirect never updates the page.
    assert_match 'data-turbo-frame="_top"', response.body

    patch me_shift_manage_position_path, params: { entry_id: entry.id, position_id: replacement.id }
    assert_redirected_to me_shift_manage_path
    assert_equal replacement.id, entry.reload.position_id
  end

  test "a just-ended shift offers resume, and resignin puts the person back on duty" do
    entry = start_shift!
    travel 2.hours
    ShiftManage.sign_off(entry, user: @person)

    get me_shift_manage_path
    assert_response :success
    assert_match "Accidentally ended the shift?", response.body

    post me_shift_manage_resignin_path, params: { entry_id: entry.id }

    assert_redirected_to me_shift_manage_path
    assert_nil entry.reload.off_duty
    assert_equal entry.id, Timesheet.find_person_on_duty(@person.id).id
  end

  test "delete mistake removes the accidental entry" do
    entry = start_shift!

    delete me_shift_manage_entry_path, params: { entry_id: entry.id }

    assert_redirected_to me_shift_manage_path
    assert_nil Timesheet.find_by(id: entry.id)
    assert TimesheetLog.where(timesheet_id: entry.id, action: TimesheetLog::DELETE_MISTAKE).exists?
  end

  test "off duty shows neither split shift nor resume, and on duty shows split shift without resume" do
    get me_shift_manage_path
    assert_response :success
    assert_select "a", text: /Split Shift/, count: 0
    assert_select "a", text: /Resume /, count: 0

    start_shift!
    get me_shift_manage_path
    assert_response :success
    assert_select "a", text: /Split Shift/
    assert_select "a", text: /Resume /, count: 0
  end

  test "the split modal lists other positions with nothing chosen, handles none, and notes short shifts" do
    entry = start_shift!

    get me_shift_manage_split_path(entry_id: entry.id)
    assert_response :success
    assert_match "No other positions are available for check-in.", response.body
    assert_select "form[action=?]", me_shift_manage_split_path, count: 0
    assert_select "select[name=position_id]", count: 0

    tech_ops = create_position!("Tech Ops")
    travel 5.minutes
    get me_shift_manage_split_path(entry_id: entry.id)
    assert_response :success
    assert_match 'data-turbo-frame="_top"', response.body
    assert_match "use Correct Position instead", response.body
    assert_select "select[name=position_id] option[value='']", text: "Select a position"
    assert_select "select[name=position_id] option[selected]", count: 0
    assert_select "select[name=position_id] option[value=?]", tech_ops.id.to_s, text: "Tech Ops"
    assert_select "select[name=position_id] option", text: "Sunrise Patrol", count: 0

    travel 20.minutes
    get me_shift_manage_split_path(entry_id: entry.id)
    assert_response :success
    assert_no_match "use Correct Position instead", response.body
  end

  test "splitting moves to the new position, offers resume, and resuming starts a new entry" do
    tech_ops = create_position!("Tech Ops")
    first = start_shift!
    travel 1.hour

    post me_shift_manage_split_path, params: { entry_id: first.id, position_id: tech_ops.id }

    assert_redirected_to me_shift_manage_path
    assert_equal "Sunrise Patrol shift ended. #{@person.callsign} is on shift with Tech Ops.",
                 flash[:success]
    second = Timesheet.find_person_on_duty(@person.id)
    assert_equal tech_ops.id, second.position_id
    assert_not_nil first.reload.off_duty

    follow_redirect!
    assert_select "a[href=?]", me_shift_manage_split_path(position_id: @position.id, entry_id: second.id),
                  text: /Resume Sunrise Patrol/

    travel 1.hour
    post me_shift_manage_split_path, params: { entry_id: second.id, position_id: @position.id }

    assert_redirected_to me_shift_manage_path
    third = Timesheet.find_person_on_duty(@person.id)
    assert_equal @position.id, third.position_id
    assert_not_equal first.id, third.id
    assert_equal second.id, third.previous_timesheet_id
    assert_not_nil first.reload.off_duty
  end

  test "resume hides when both positions match or when the person's status cannot check in" do
    tech_ops = create_position!("Tech Ops")
    first = start_shift!
    travel 1.hour
    second = ShiftManage.split(first, position_id: tech_ops.id, user: @person).entry

    second.update_columns(position_id: @position.id)
    get me_shift_manage_path
    assert_response :success
    assert_select "a", text: /Resume /, count: 0

    second.update_columns(position_id: tech_ops.id)
    @person.update_columns(status: Person::AUDITOR)
    get me_shift_manage_path
    assert_response :success
    assert_select "a", text: /Resume /, count: 0
    assert_select "a", text: /Split Shift/, count: 0
  end

  test "resume confirm message escapes position titles once" do
    prev_pos = create_position!("R&D <Alpha>")
    curr_pos = create_position!("Ops & <Beta>")
    first = Timesheet.new(person_id: @person.id, position_id: prev_pos.id, on_duty: Current.time)
    first.save!(validate: false)
    travel 1.hour
    ShiftManage.split(first, position_id: curr_pos.id, user: @person)

    get me_shift_manage_path
    assert_response :success

    links = css_select("a[data-turbo-confirm]").select { |node| node.text.include?("Resume R&D <Alpha>") }
    assert_equal 1, links.size
    confirm = links.first["data-turbo-confirm"]
    assert_includes confirm, "R&amp;D &lt;Alpha&gt;"
    assert_includes confirm, "Ops &amp; &lt;Beta&gt;"
    assert_not_includes confirm, "R&D <Alpha>"
    assert_not_includes confirm, "Ops & <Beta>"
    assert_not_includes confirm, "&amp;amp;"
    assert_not_includes confirm, "&amp;lt;"
  end

  test "a blocked split renders the blocker modal posting back to split and leaves the shift running" do
    blocked = create_position!("Blocked Split", no_training_required: false)
    entry = start_shift!

    assert_no_difference "Timesheet.count" do
      post me_shift_manage_split_path, params: { entry_id: entry.id, position_id: blocked.id }
    end

    assert_response :success
    assert_match "New Shift Is Blocked", response.body
    assert_match "Refer the person to the HQ Lead", response.body
    assert_nil entry.reload.off_duty
    assert_equal entry.id, Timesheet.find_person_on_duty(@person.id).id

    grant_role(@person, Role::CAN_FORCE_SHIFT)
    assert_no_difference "Timesheet.count" do
      post me_shift_manage_split_path, params: { entry_id: entry.id, position_id: blocked.id }
    end
    assert_response :success
    assert_select "form[action=?][method=post]", me_shift_manage_split_path
    assert_select "input[name=entry_id][value=?]", entry.id.to_s
    assert_select "input[name=position_id][value=?]", blocked.id.to_s
    assert_nil entry.reload.off_duty

    post me_shift_manage_split_path,
         params: { entry_id: entry.id, position_id: blocked.id,
                   force_sign_in: 1, signin_force_reason: "trainer confirmed" }
    assert_redirected_to me_shift_manage_path
    new_entry = Timesheet.find_person_on_duty(@person.id)
    assert_equal blocked.id, new_entry.position_id
    assert new_entry.was_signin_forced
  end

  test "splitting with a stale entry id is refused and leaves the shift running" do
    tech_ops = create_position!("Tech Ops")
    entry = start_shift!

    assert_no_difference "Timesheet.count" do
      post me_shift_manage_split_path, params: { entry_id: entry.id + 1, position_id: tech_ops.id }
    end

    assert_redirected_to me_shift_manage_path
    assert_match "changed since the page was loaded", flash[:error]
    assert_nil entry.reload.off_duty
  end

  test "splitting into the same position, or none, is refused in words and leaves the shift running" do
    entry = start_shift!

    { @position.id => "#{@person.callsign} is already on shift with that position.",
      [@position.id] => "#{@person.callsign} is already on shift with that position.",
      "" => "#{@person.callsign} does not hold that position. The current shift is still running.",
      { a: 1 } => "#{@person.callsign} does not hold that position. The current shift is still running." }.each do |position_id, message|
      assert_no_difference "Timesheet.count" do
        post me_shift_manage_split_path, params: { entry_id: entry.id, position_id: }
      end

      assert_redirected_to me_shift_manage_path
      assert_equal message, flash[:error]
      assert_nil entry.reload.off_duty
    end
  end

  test "splitting an inactive person's shift opens the account restored dialog on the next page" do
    tech_ops = create_position!("Tech Ops")
    @person.update_columns(status: Person::INACTIVE)
    entry = start_shift!
    travel 1.hour

    post me_shift_manage_split_path, params: { entry_id: entry.id, position_id: tech_ops.id }

    assert_redirected_to me_shift_manage_path
    assert_equal Person::ACTIVE, @person.reload.status
    follow_redirect!
    assert_select "dialog#shift-converted-modal", text: /Account Restored to Active/
  end

  test "resume confirmation warns when the current shift is under 15 minutes old and drops it from 15 on" do
    tech_ops = create_position!("Tech Ops")
    first = start_shift!
    travel 1.hour
    ShiftManage.split(first, position_id: tech_ops.id, user: @person)

    travel 5.minutes
    get me_shift_manage_path
    assert_response :success
    confirm = css_select("a[data-turbo-confirm]").find { |node| node.text.include?("Resume Sunrise Patrol") }["data-turbo-confirm"]
    assert_includes confirm, "less than 15 minutes old"
    assert_includes confirm, "press End Shift"

    travel 10.minutes
    get me_shift_manage_path
    assert_response :success
    confirm = css_select("a[data-turbo-confirm]").find { |node| node.text.include?("Resume Sunrise Patrol") }["data-turbo-confirm"]
    assert_not_includes confirm, "less than 15 minutes old"
    assert_not_includes confirm, "press End Shift"
  end

  test "resume hides when the previous position is no longer held" do
    tech_ops = create_position!("Tech Ops")
    first = start_shift!
    travel 1.hour
    ShiftManage.split(first, position_id: tech_ops.id, user: @person)
    PersonPosition.where(person_id: @person.id, position_id: @position.id).delete_all

    get me_shift_manage_path
    assert_response :success
    assert_select "a", text: /Resume /, count: 0
  end

  test "an unreviewed entry does not withhold Split Shift on the self-serve page" do
    unreviewed = Timesheet.new(person_id: @person.id, position_id: @position.id,
                               on_duty: 3.hours.ago, off_duty: 2.hours.ago,
                               review_status: Timesheet::STATUS_UNVERIFIED)
    unreviewed.save!(validate: false)
    start_shift!

    get me_shift_manage_path
    assert_response :success
    assert_select "a", text: /Split Shift/
    assert_select "a[hidden]", text: /Split Shift/, count: 0
  end

  test "ending a shift that already changed reports that the shift status changed" do
    entry = start_shift!
    travel 1.hour
    original = ShiftManage.method(:sign_off)
    ShiftManage.define_singleton_method(:sign_off) { |e, user:| ShiftManage::Result.new(status: :already_signed_off, entry: e) }
    begin
      post me_shift_manage_end_path, params: { entry_id: entry.id }
    ensure
      ShiftManage.define_singleton_method(:sign_off, original)
    end

    assert_redirected_to me_shift_manage_path
    assert_match "changed since the page was loaded", flash[:error]
    assert_nil flash[:success]
  end

  private

  def create_position!(title, no_training_required: true)
    position = Position.create!(title:, active: true, no_training_required:)
    PersonPosition.create!(person_id: @person.id, position_id: position.id)
    position
  end

  def start_shift!
    entry = Timesheet.new(person_id: @person.id, position_id: @position.id, on_duty: Current.time)
    entry.save!(validate: false)
    entry
  end
end
