# frozen_string_literal: true

require "test_helper"

class Vc::SpigotFlowReportControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TimesheetAdminTestHelper
  include PersonPhotoTestHelper # create_photo
  include ReportCardTestHelper  # assert_report_card / card_answer / assert_no_card_question
  include ActiveSupport::Testing::TimeHelpers

  setup do
    @admin = person(:auditor_ranger)
    @vc = person(:echelon_ranger)
    @em = person(:ranger_with_custom_gender)

    ensure_role(Role::ADMIN, "Admin")
    ensure_role(Role::VC_INTERFACE, "Volunteer Coordinator")
    ensure_role(Role::EVENT_MANAGEMENT, "Event Management")

    grant_role(@admin, Role::ADMIN)
    grant_role(@vc, Role::VC_INTERFACE)
    grant_role(@em, Role::EVENT_MANAGEMENT)
  end

  # The year must sit between SpigotFlowReport::SALESFORCE_CUTOVER_YEAR (below
  # it the report reads person_status, not applications) and the current year
  # (setup_year rejects future years).
  def create_application(person:)
    ProspectiveApplication.create!(
      bpguid: "SPIGOT-CTRL", email: "spigot-ctrl@example.com", year: 2025,
      status: ProspectiveApplication::STATUS_CREATED, person:,
      created_at: Time.zone.parse("2025-03-01 10:00")
    )
  end

  test "admin can view the report" do
    sign_in_as(@admin)

    get vc_spigot_flow_report_path

    assert_response :success
    assert_match "Spigot Flow", response.body
  end

  test "vc can view the report" do
    sign_in_as(@vc)

    get vc_spigot_flow_report_path

    assert_response :success
  end

  test "event management cannot view the report" do
    sign_in_as(@em)

    get vc_spigot_flow_report_path

    assert_redirected_to me_root_path
  end

  test "milestone counts link to the people who reached them" do
    sign_in_as(@admin)
    applicant = person(:prospective_ranger)
    create_application(person: applicant)

    get vc_spigot_flow_report_path(year: 2025)

    assert_response :success
    assert_select "tbody#spigot-days-2025-02-24.hidden th", text: "Sat Mar 1"
    assert_select "button[data-toggle-dom-id-value=spigot-days-2025-02-24]", text: "Feb 24 – Mar 2"
    # Waiting at Created, in the week, and on the day.
    %w[waiting-created week-2025-02-24-created 2025-03-01-created].each do |key|
      assert_select "button[popovertarget=spigot-#{key}]", text: "1"
      assert_select "#spigot-#{key} a[href='#{person_path(applicant)}']", text: applicant.callsign
    end
  end

  # Someone who stopped at Created is the only one who has stopped, so the
  # badge is on that row, and the slide-out says what the badge means.
  test "the funnel marks the milestone where most applicants stop" do
    sign_in_as(@admin)
    create_application(person: person(:prospective_ranger))

    get vc_spigot_flow_report_path(year: 2025)

    marked = css_select("tr").select { |row| row.text.include?("Most Stop Here") }
    assert_equal ["Created"], marked.map { |row| row.at_css("th").children.first.text.squish }
    assert_match(/most applicants are waiting/, card_answer("What does “Most Stop Here” mark?"))
  end

  # The 2025 fixtures hold a finished online course with no login or photo.
  test "a milestone with no record in the year is left out of the funnel and explained" do
    question = "Why is a milestone missing from the funnel?"
    sign_in_as(@admin)
    applicant = person(:prospective_ranger)
    create_application(person: applicant)

    get vc_spigot_flow_report_path(year: 2025)

    assert_match(/reaching First Login or Photo Approved in the 2025 intake cycle/, card_answer(question))
    assert_select "section th[scope=row]", text: "First Login", count: 0

    ActionLog.create!(person_id: applicant.id, event: "auth-login", message: "",
                      created_at: Time.zone.parse("2025-03-02 10:00"))
    create_photo(person: applicant, status: PersonPhoto::APPROVED, reviewed_at: Time.zone.parse("2025-03-08 10:00"))
    get vc_spigot_flow_report_path(year: 2025)

    assert_no_card_question question
    assert_select "section th[scope=row]", text: "First Login"
    assert_select "#spigot-waiting-photo_approved a", text: applicant.callsign
  end

  # Every pair in the card explains the funnel or the weekly counts, so a year
  # with no applicant activity has neither. No fixture records any for 2024.
  test "the card explains the tables where there are any" do
    sign_in_as(@admin)
    create_application(person: person(:prospective_ranger))

    get vc_spigot_flow_report_path(year: 2025)

    assert_report_card

    get vc_spigot_flow_report_path(year: 2024)

    assert_match(/No applicant activity was found/, response.body)
    assert_report_card count: 0
  end

  # The row for milestones carried over from an earlier intake is drawn only
  # when there is one, so the pair about it comes and goes with the row.
  test "the card explains the previous-years row only when the table has one" do
    question = "What is the “Previous Years” row?"
    sign_in_as(@admin)
    applicant = person(:prospective_ranger)
    create_application(person: applicant)
    photo = create_photo(person: applicant, status: PersonPhoto::APPROVED,
                         reviewed_at: Time.zone.parse("2024-12-01 10:00"))

    get vc_spigot_flow_report_path(year: 2025)

    assert_match(/prior intake cycle/, card_answer(question))

    PersonPhoto.where(id: photo.id).delete_all
    get vc_spigot_flow_report_path(year: 2025)

    assert_report_card
    assert_no_card_question question
  end

  test "csv export returns counts per day" do
    sign_in_as(@admin)
    create_application(person: person(:prospective_ranger))

    get vc_spigot_flow_report_path(year: 2025, format: :csv)

    assert_response :success
    assert_equal "text/csv", response.media_type
    assert_match 'filename="2025-spigot-flow.csv"', response.headers["Content-Disposition"]

    lines = response.body.split("\n")
    assert_equal "Date,Imported,Created,First Login,BMID Photo Approved,Online Trained," \
                 "Sign Up For Training,Trained,Dropped,Alpha Sign Up", lines.first
    assert_includes lines, "2025-03-01,1,1,,,,,,,"
  end

  test "in August 2026 the report admits year 2027 and files next-year applications under 2027 only" do
    travel_to Time.zone.local(2026, 8, 20, 12, 0, 0)
    Current.reset
    sign_in_as(@vc)

    ProspectiveApplication.create!(
      email: "next.year.spigot@example.com", year: 2027,
      status: ProspectiveApplication::STATUS_QUEUED,
      created_at: Time.zone.parse("2026-08-15 10:00")
    )
    ProspectiveApplication.create!(
      email: "unfinished.spigot@example.com", year: 2027,
      status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY,
      created_at: Time.zone.parse("2026-08-16 10:00")
    )

    get vc_spigot_flow_report_path(year: 2027)
    assert_response :success
    assert_select "select#year-selector-compact option[value='2027'][selected]"
    assert_match "Sat Aug 15, 2026", response.body
    assert_no_match(/Sun Aug 16, 2026/, response.body)

    get vc_spigot_flow_report_path(year: 2026)
    assert_response :success
    assert_no_match(/Sat Aug 15/, response.body)
  ensure
    Current.reset
    travel_back
  end
end
