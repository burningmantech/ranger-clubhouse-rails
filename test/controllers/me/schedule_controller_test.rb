# frozen_string_literal: true

require "test_helper"

class Me::ScheduleControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TrainingSlotTestHelper
  include PersonPhotoTestHelper

  test "index uses the custom message for excepted statuses" do
    sign_in_as(person(:bonked_ranger))

    get me_schedule_url

    assert_redirected_to me_root_path
    assert_equal "You are not permitted to sign up for trainings or shifts at this time.", flash[:error]
  end

  # A removal the store refuses is an error, not a success.
  test "destroy reports a failed removal as an error" do
    person = person(:active_ranger)
    sign_in_as(person)
    slot = create_slot(positions(:council_manager), begins: 1.year.from_now)
    sign_up(person, slot)
    failed = Scheduling::Signup::SignupResult.from(Scheduling::Verdict::Failed.new(status: Scheduling::STATUS_DB_FAILURE))
    original = Scheduling::Signup.method(:remove)
    Scheduling::Signup.define_singleton_method(:remove) { |*_args| failed }

    begin
      delete me_schedule_destroy_url(slot)
    ensure
      Scheduling::Signup.define_singleton_method(:remove, original)
    end

    assert_redirected_to me_schedule_path(year: Current.year)
    assert_equal "The shift could not be removed. Reload the page and try again.", flash[:error]
    assert_nil flash[:success]
  end

  # A blocked applicant gets the same schedule page as everyone else: the
  # blockers banner above a closed schedule gate, with no separate Training
  # session list for slots they have not signed up for.
  # Pinned to July: the schedule lists only this year's shifts, and 40 days
  # either side of a late-November or January date crosses into another year.
  test "index treats a blocked applicant like other users without listing unsigned training sessions" do
    travel_to Time.zone.local(Current.year, 7, 1, 12) do
      training = Position.find_or_create_by!(id: Position::TRAINING) do |position|
        position.title = "In-Person Training"
        position.type = Position::TYPE_TRAINING
        position.active = true
      end
      applicant = person(:alpha_ranger)
      PersonPosition.find_or_create_by!(person: applicant, position: training)
      upcoming = create_slot(training, begins: 40.days.from_now, description: "Reno - Full Day")
      past = create_slot(training, begins: 40.days.ago, description: "Oakland - Full Day")
      sign_in_as(applicant)

      get me_schedule_url

      assert_response :success
      # An applicant's missing course is a requirement, so it is listed under
      # "Action Required" rather than given the Ranger-only "Online Course Required" heading.
      assert_select "[role=alert] li", text: /Online Course/
      assert_select "#schedule-gate:not([open]) > summary", text: /View Schedule/
      assert_select "[role=heading], h2",
                    text: /Upcoming Sessions|Past Sessions|In-Person Training Sessions/, count: 0
      assert_select "turbo-frame#slot_#{upcoming.id}", count: 0
      assert_select "turbo-frame#slot_#{past.id}", count: 0
      assert_no_match "Reno - Full Day", response.body
      assert_no_match "Oakland - Full Day", response.body
    end
  end

  # A blocked applicant holding a sign-up sees it in the normal Upcoming Shifts
  # list behind the closed schedule gate, with its remove control.
  test "index shows a blocked applicant's signed-up shift in upcoming shifts" do
    travel_to Time.zone.local(Current.year, 7, 1, 12) do
      training = Position.find_or_create_by!(id: Position::TRAINING) do |position|
        position.title = "In-Person Training"
        position.type = Position::TYPE_TRAINING
        position.active = true
      end
      applicant = person(:alpha_ranger)
      PersonPosition.find_or_create_by!(person: applicant, position: training)
      upcoming = create_slot(training, begins: 40.days.from_now, description: "Reno - Full Day")
      sign_up(applicant, upcoming)
      sign_in_as(applicant)

      get me_schedule_url

      assert_response :success
      assert_select "#schedule-gate:not([open])" do
        assert_select "[role=heading]", text: /Upcoming Shifts \(1 sign-up\)/
        assert_select "[aria-labelledby='slot-#{upcoming.id}-title']", text: /Reno - Full Day/
        assert_select "a[href=?]", me_schedule_destroy_path(slot_id: upcoming.id, year: Current.year),
                      text: /Remove from Schedule/
      end
    end
  end

  # Applicants never get the Burn Weekend shift recommendation, even when they
  # have cleared every sign-up requirement so the normal schedule renders.
  test "index never recommends a burn weekend shift to an applicant" do
    Position.find_or_create_by!(id: Position::TRAINING) do |position|
      position.title = "In-Person Training"
      position.type = Position::TYPE_TRAINING
      position.active = true
    end
    applicant = person(:alpha_ranger)
    applicant.update!(reviewed_pi_at: Current.time, callsign_approved: true, bpguid: "test-bpguid")
    create_photo(person: applicant, status: PersonPhoto::APPROVED)
    PersonOnlineCourse.create!(person: applicant, online_course: online_course(:training_all_2026),
                               position_id: Position::TRAINING, year: Current.year, completed_at: Current.time)
    sign_in_as(applicant)

    original = BurnWeekendShiftRecommendation.method(:recommend?)
    BurnWeekendShiftRecommendation.define_singleton_method(:recommend?) { |*_args| true }

    begin
      get me_schedule_url
    ensure
      BurnWeekendShiftRecommendation.define_singleton_method(:recommend?, original)
    end

    assert_response :success
    assert_select "#schedule-gate[open]"
    assert_no_match "Burn Weekend — Your Help Is Needed", response.body
  end

  # A Prospective is not a rangering status (Person::WORKING_STATUSES), and the
  # phone button is their only way to Available Sign-Ups: the side rail is
  # desktop-only. Two links: the phone button and the rail's action box.
  test "index links a Prospective to available sign-ups at every width" do
    sign_in_as(person(:prospective_ranger))

    get me_schedule_url

    assert_response :success
    assert_select "#schedule-gate a[href=?]", me_available_sign_up_path(year: Current.year), count: 2
    assert_select "#schedule-gate .lg\\:hidden a[href=?]", me_available_sign_up_path(year: Current.year), count: 1
  end

  test "index hides the schedule behind the blocker warning until it is opened" do
    ranger = person(:active_ranger)
    ranger.update!(callsign_approved: false)
    sign_in_as(ranger)

    get me_schedule_url

    assert_response :success
    assert_select "#schedule-gate:not([open]) > summary", text: /View Schedule/
    assert_select "#schedule-gate:not([open]) a[href=?]", me_available_sign_up_path(year: Current.year)

    # A past year has no blockers, so the gate renders already open.
    get me_schedule_url(year: Current.year - 1)

    assert_response :success
    assert_select "#schedule-gate[open]"
  end

  # Volunteers see the venue only when it is virtual. One shift per venue, on
  # separate days so no overlap badge appears, pinned inside the year because
  # the schedule lists only the selected year's sign-ups.
  test "index badges a signed-up virtual shift and no other venue" do
    travel_to Time.zone.local(Current.year, 7, 1, 12) do
      ranger = person(:active_ranger)
      # Signup.add holds a Ranger to the sign-up requirements; the fixture lacks only the photo.
      create_photo(person: ranger, status: PersonPhoto::APPROVED)
      position = positions(:council_manager)
      slots = Slot::VENUE_LABELS.keys.each_with_index.to_h do |venue, day|
        slot = create_slot(position, begins: Time.zone.local(Current.year, 8, 20 + day, 10),
                                     description: "Shift #{day}", venue:)
        assert_kind_of Scheduling::Verdict::Accepted, Scheduling::Signup.add(ranger, slot).verdict
        [venue, slot]
      end
      sign_in_as(ranger)

      get me_schedule_url

      assert_response :success
      assert_select "[aria-labelledby='slot-#{slots[Slot::VENUE_VIRTUAL].id}-title'] .badge", text: "Virtual / Online"
      slots.except(Slot::VENUE_VIRTUAL).each do |venue, slot|
        assert_select "[aria-labelledby='slot-#{slot.id}-title'] .badge", count: 0
        assert_select "body", { text: /#{Regexp.escape(Slot::VENUE_LABELS[venue])}/, count: 0 }, venue
      end
    end
  end

  # TR-ACTIONS-1-02: a shift deleted while the schedule is open redirects with an error, not a 404.
  test "signups for a deleted shift redirects to the schedule" do
    sign_in_as(person(:active_ranger))

    get me_schedule_signups_url(Slot.maximum(:id).to_i + 1)

    assert_redirected_to me_schedule_path
    assert_equal "No such slot", flash[:error]
  end

  # The schedule audit log is a Person page only.
  test "index offers no audit log" do
    sign_in_as(person(:active_ranger))

    get me_schedule_url(year: Current.year - 1)

    assert_response :success
    assert_select "a", text: /Audit Log/, count: 0
  end
end
