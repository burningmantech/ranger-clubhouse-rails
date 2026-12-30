# frozen_string_literal: true

require "test_helper"

class Person::SchedulingControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include ReportCardTestHelper
  include TrainingSlotTestHelper

  SELF_QUESTION = "Who is “#{Person::SchedulingHelper::SCHEDULE_LOG_SELF}”?".freeze

  setup do
    Rails.cache.clear

    @target = person(:active_ranger)
    @viewer = person(:auditor_ranger)
    @past_year = Current.year - 1
    @position = positions(:training_lead)

    ensure_role(Role::ADMIN, "Admin")
    grant_role(@viewer, Role::ADMIN)
  end

  teardown do
    Rails.cache.clear
  end

  test "schedule page renders with person namespace links" do
    sign_in_as(@viewer)

    get person_scheduling_path(@target, year: Current.year)

    assert_response :success
    assert_select "#schedule-header", text: /Schedule \/ Sign-Ups/
    assert_select "a[href='#{person_path(@target)}']", text: /#{@target.callsign}/
    assert_select "a[href='#{person_scheduling_sign_ups_path(@target, year: Current.year)}']"
    # Once in the phone stack, once in the desktop rail.
    assert_select "a[href=?]", person_scheduling_log_path(@target, year: Current.year), text: /Audit Log/, count: 2
  end

  test "audit log lists each shift with who signed the person up and who removed them" do
    slot = create_slot(@position, begins: Time.zone.local(@past_year, 8, 25, 8), description: "Reno")
    ActionLog.create!(event: "person-slot-add", message: "added", person_id: @target.id,
                      target_person_id: @target.id, data: { "slot_id" => slot.id },
                      created_at: Time.zone.local(@past_year, 6, 15, 12))
    ActionLog.create!(event: "person-slot-remove", message: "position revoked", person_id: @viewer.id,
                      target_person_id: @target.id, data: { "slot_id" => slot.id },
                      created_at: Time.zone.local(@past_year, 7, 15, 12))
    sign_in_as(@viewer)

    get person_scheduling_log_path(@target, year: @past_year)

    assert_response :success
    assert_select "#schedule-log-header", text: /#{@past_year} Schedule Audit Log/
    assert_select "a[href=?]", person_scheduling_path(@target, year: @past_year), text: /Schedule/
    assert_report_card
    assert_match(/made the change/, card_answer(SELF_QUESTION))
    assert_select "tbody tr", count: 1 do
      assert_select "th", text: /#{@position.title}\s+Reno/
      assert_select ".badge", text: /Removed/
      assert_select "td", text: /by\s+self/
      assert_select "td a[href=?]", person_path(@viewer), text: @viewer.callsign
      assert_select "td", text: /Position revoked/
    end
  end

  # The schedule page links here from years before the log began.
  test "audit log keeps its year and its card's rules on a year with no changes" do
    sign_in_as(@viewer)
    year = ScheduleLog::FIRST_YEAR - 1

    get person_scheduling_log_path(@target, year:)

    assert_response :success
    assert_select "option[value=?][selected=selected]", year.to_s
    assert_report_card
    assert_match(/year it was made in/, card_answer("Which year is a change listed under?"))
    assert_no_card_question(SELF_QUESTION)
    assert_select "table", count: 0
    assert_includes response.body, "This log starts in #{ScheduleLog::FIRST_YEAR}."
  end

  # Rows are picked by the year of the change, so a shift of another year says so.
  test "audit log prints the year of a shift from another year" do
    slot = create_slot(@position, begins: Time.zone.local(Current.year, 1, 10, 9))
    ActionLog.create!(event: "person-slot-add", message: "added", person_id: @target.id,
                      target_person_id: @target.id, data: { "slot_id" => slot.id },
                      created_at: Time.zone.local(@past_year, 11, 15, 12))
    sign_in_as(@viewer)

    get person_scheduling_log_path(@target, year: @past_year)

    assert_response :success
    assert_select "tbody td", text: /Jan 10, #{Current.year} @ 09:00/
  end

  test "signup summary page renders shared template for person namespace" do
    sign_in_as(@viewer)

    get person_scheduling_signup_summary_path(@target, year: Current.year)

    assert_response :success
    assert_select "#hours-credits-header", text: /Hours & Credits/
    assert_select "a[href='#{person_scheduling_path(@target, year: Current.year)}']", text: /Schedule/
  end

  test "qualifications page renders for person namespace" do
    sign_in_as(@viewer)

    get person_scheduling_qualifications_path(@target, year: Current.year)

    assert_response :success
    assert_select "#qualifications-header", text: /Qualifications/
    assert_select "a[href='#{person_scheduling_path(@target, year: Current.year)}']",
                  text: /#{Current.year} Schedule & Sign-Ups/
    assert_select "#qualifications-next-step a[href=?]", person_scheduling_sign_ups_path(@target)
  end

  test "available sign-ups pages render shared person templates" do
    PersonPosition.find_or_create_by!(person: @target, position: @position)
    slot = Slot.create!(
      position: @position,
      begins: Time.zone.local(@past_year, 8, 25, 8, 0, 0),
      ends: Time.zone.local(@past_year, 8, 25, 14, 0, 0),
      max: 10,
      active: true,
      timezone: "America/Los_Angeles"
    )

    sign_in_as(@viewer)

    get person_scheduling_sign_ups_path(@target, year: @past_year)

    assert_response :success
    assert_select "a[href='#{person_scheduling_path(@target)}'].active", text: /Schedule/
    # A past year has nothing left to sign up for: the row keeps its plain count, no ledger.
    assert_select "a[href='#{person_scheduling_sign_ups_position_path(@target, position_id: @position.id, year: @past_year)}']" do
      assert_select "span.text-stone-subtle", text: "1 shift"
      assert_select ".tabular-nums", count: 0
    end

    get person_scheduling_sign_ups_position_path(@target, position_id: @position.id, year: @past_year)

    assert_response :success
    assert_select "#position-shifts-header", text: /#{@position.title} Shifts/
    assert_select "turbo-frame##{ActionView::RecordIdentifier.dom_id(slot)}"
  end

  test "signups action renders people signed up partial in person namespace" do
    PersonPosition.find_or_create_by!(person: @target, position: @position)
    slot = Slot.create!(
      position: @position,
      begins: 2.days.from_now,
      ends: 2.days.from_now + 6.hours,
      max: 10,
      active: true,
      timezone: "America/Los_Angeles"
    )
    PersonSlot.create!(person: @target, slot:)

    sign_in_as(@viewer)

    get person_scheduling_signups_path(@target, slot_id: slot.id)

    assert_response :success
    assert_includes @response.body, @target.callsign
  end

  # The additional-info modal renders common/scheduling/_mvr_eligible. That
  # partial used to be referenced by its bare name, which Rails resolves against
  # the controller's _prefixes — so it only ever found the copy under
  # me/available_sign_ups and raised MissingTemplate in this namespace.
  test "signing up for an MVR position renders the additional info modal" do
    travel_to Time.zone.local(Current.year, 7, 1, 12) # the shift two days ahead must stay in this year
    # Clear the current-year signup requirements, which would otherwise bounce
    # the request before it reaches the signup.
    @target.update!(bpguid: "test-bpguid")
    PersonPhoto.create!(person: @target, status: PersonPhoto::APPROVED,
                        image_filename: "", orig_filename: "", profile_filename: "")
    # MVRDeadline has no default; retrieve_mvr_deadline can't parse a blank one.
    Setting.find_or_create_by(name: Setting::MVR_DEADLINE).update!(value: "08-01")
    Rails.cache.clear

    position = Position.create!(title: "Test MVR Position", mvr_signup_eligible: true, active: true)
    PersonPosition.find_or_create_by!(person: @target, position:)
    slot = Slot.create!(
      position:,
      begins: 2.days.from_now,
      ends: 2.days.from_now + 6.hours,
      max: 10,
      active: true,
      timezone: "America/Los_Angeles"
    )

    sign_in_as(@viewer)

    post person_scheduling_sign_ups_slot_path(@target, position_id: position.id, slot_id: slot.id),
         as: :turbo_stream

    assert_response :success
    assert_includes @response.body, "You Can Now Submit an MVR Request"
  end

  # The applicant has unmet requirements, so the pages open read-only for everyone else.
  test "a mentor forces an Alpha sign-up, and no other position's" do
    mentor = person(:ranger_with_custom_gender)
    ensure_role(Role::MENTOR_INTERFACE, "Mentor")
    grant_role(mentor, Role::MENTOR_INTERFACE)
    alpha = Position.find_or_initialize_by(id: Position::ALPHA)
    alpha.update!(title: "Alpha", active: true)
    applicant = person(:alpha_ranger)
    travel_to Time.zone.local(Current.year, 6, 15, 12)
    alpha_slot, other_slot = [alpha, @position].map do |position|
      PersonPosition.find_or_create_by!(person: applicant, position:)
      create_slot(position, begins: 1.hour.from_now)
    end
    sign_in_as(mentor)

    get person_scheduling_sign_ups_position_path(applicant, position_id: alpha.id)
    assert_select "turbo-frame#slot_#{alpha_slot.id} a", text: /Add to Schedule/
    get person_scheduling_sign_ups_position_path(applicant, position_id: @position.id)
    assert_select "turbo-frame#slot_#{other_slot.id}"
    assert_select "a", text: /Add to Schedule/, count: 0

    post person_scheduling_sign_ups_slot_path(applicant, position_id: alpha.id, slot_id: alpha_slot.id),
         as: :turbo_stream
    assert_includes @response.body, "Add Anyway"

    [alpha_slot, other_slot].each do |slot|
      post person_scheduling_sign_ups_slot_path(applicant, position_id: slot.position_id, slot_id: slot.id),
           params: { force: "1" }, as: :turbo_stream
    end
    assert PersonSlot.have_slot?(applicant.id, alpha_slot.id)
    assert_not PersonSlot.have_slot?(applicant.id, other_slot.id)
  end

  test "a mentor removes an ended Alpha sign-up, and no other position's" do
    mentor = person(:ranger_with_custom_gender)
    ensure_role(Role::MENTOR_INTERFACE, "Mentor")
    grant_role(mentor, Role::MENTOR_INTERFACE)
    alpha = Position.find_or_initialize_by(id: Position::ALPHA)
    alpha.update!(title: "Alpha", active: true)
    applicant = person(:alpha_ranger)
    travel_to Time.zone.local(Current.year, 6, 15, 12)
    sign_in_as(mentor)

    { alpha => true, @position => false }.each do |position, removable|
      PersonPosition.find_or_create_by!(person: applicant, position:)
      slot = create_slot(position, begins: 2.days.ago)
      PersonSlot.create!(person: applicant, slot:)

      get person_scheduling_sign_ups_position_path(applicant, position_id: position.id)
      assert_select "turbo-frame#slot_#{slot.id}"
      assert_select "a", { text: /Remove from Schedule/, count: removable ? 1 : 0 }, position.title

      delete person_scheduling_sign_ups_slot_path(applicant, position_id: position.id, slot_id: slot.id), as: :turbo_stream
      assert_equal removable, !PersonSlot.have_slot?(applicant.id, slot.id), position.title
    end
  end

  test "a past year's shifts offer no forced sign-up or removal" do
    PersonPosition.find_or_create_by!(person: @target, position: @position)
    slot, held = [8, 16].map { create_slot(@position, begins: Time.zone.local(@past_year, 8, 25, it)) }
    PersonSlot.create!(person: @target, slot: held)
    sign_in_as(@viewer)

    get person_scheduling_sign_ups_position_path(@target, position_id: @position.id, year: @past_year)

    assert_select "turbo-frame#slot_#{slot.id}"
    assert_select "turbo-frame#slot_#{held.id}"
    assert_select "a", text: /Add to Schedule|Remove from Schedule/, count: 0

    post person_scheduling_sign_ups_slot_path(@target, position_id: @position.id, slot_id: slot.id, year: @past_year),
         params: { force: "1" }, as: :turbo_stream
    assert_response :success
    assert_not PersonSlot.have_slot?(@target.id, slot.id)
  end

  private

  def ensure_role(id, title)
    role = Role.find_or_initialize_by(id:)
    role.title = title
    role.save!
  end

  def grant_role(person, role_id)
    PersonRole.find_or_create_by!(person_id: person.id, role_id:)
    RoleManager.purge_person(person.id.to_s)
  end
end
