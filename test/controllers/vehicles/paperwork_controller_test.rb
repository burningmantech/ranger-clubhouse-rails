# frozen_string_literal: true

require "test_helper"

class Vehicles::PaperworkControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include AuthorizationTestHelper
  include TimesheetAdminTestHelper # ensure_role / grant_role
  include ReportCardTestHelper     # card_answer
  include ActiveSupport::Testing::TimeHelpers

  YEAR = 2026

  setup do
    travel_to Time.zone.local(YEAR, 4, 16, 12, 0, 0)
    Rails.cache.clear
    Current.reset

    PersonEvent.delete_all
    PersonAgreement.delete_all
    PersonAuthorization.delete_all
    PersonSlot.delete_all
    Slot.delete_all

    @event_manager = person(:echelon_ranger)
    @vehicle_editor = person(:active_ranger)
    @prospective = person(:prospective_ranger)
    @unauthorized = person(:ranger_with_custom_gender)

    ensure_role(Role::EVENT_MANAGEMENT, "Event Management")
    ensure_role(Role::VEHICLE_INFO_UPDATE, "Vehicle Info Update")
    ensure_role(Role::TRAINING_INTERFACE, "Trainer")

    grant_role(@event_manager, Role::EVENT_MANAGEMENT)
    grant_role(@vehicle_editor, Role::VEHICLE_INFO_UPDATE)
    grant_role(@unauthorized, Role::TRAINING_INTERFACE)
  end

  teardown do
    Current.reset
    travel_back
    Rails.cache.clear
  end

  # ---------------------------------------------------------------- gates ----

  test "an anonymous visitor is sent to the login page" do
    get vehicles_paperwork_path

    assert_redirected_to root_path
  end

  test "a user with no relevant role cannot reach the report" do
    sign_in_as(@unauthorized)

    get vehicles_paperwork_path

    assert_redirected_to me_root_path
  end

  test "the vehicles sidebar shows only the items the reader may reach" do
    sign_in_as(@event_manager)
    get vehicles_paperwork_path
    assert_select "#sidebar-drawer-content a[href^='/vehicles/registry']"

    sign_in_as(@vehicle_editor)
    get vehicles_paperwork_path
    assert_select "#sidebar-drawer-content a[href^='/vehicles/paperwork']"
    assert_select "#sidebar-drawer-content a[href^='/vehicles/registry']", count: 0
  end

  test "event management may read the report" do
    sign_in_as(@event_manager)

    get vehicles_paperwork_path

    assert_response :success
  end

  test "a vehicle info update holder may read the report" do
    sign_in_as(@vehicle_editor)

    get vehicles_paperwork_path

    assert_response :success
  end

  test "a vehicle info update holder is given a link to the page they can open" do
    sign_in_as(@vehicle_editor)

    get me_menu_path

    assert_response :success
    assert_select "a[href*='/vehicles/paperwork']"
    assert_select "a[href*='/vehicles/registry']", false
  end

  test "event management still sees both vehicle links" do
    sign_in_as(@event_manager)

    get me_menu_path

    assert_response :success
    assert_select "a[href*='/vehicles/paperwork']"
    assert_select "a[href*='/vehicles/registry']"
  end

  # ----------------------------------------------------------------- page ----

  test "the roster lists an eligible ranger with the reason they are listed" do
    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    sign_in_as(@event_manager)

    get vehicles_paperwork_path

    assert_response :success
    assert_select "a", text: @vehicle_editor.callsign
    assert_select "td", text: /Khaki Delegation/
  end

  test "the table renders every column with a matching cell on each row" do
    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    record_authorization(@vehicle_editor, PersonAuthorization::PERSONAL_VEHICLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    sign_in_as(@event_manager)

    get vehicles_paperwork_path

    assert_response :success
    assert_select "thead th", 8
    assert_select "tbody tr:not(.table-detail-row):first-child > *", 8

    ["Record Eligible Via", "Eligible Sign-Ups", "Personal Vehicle Eligible Via"].each do |heading|
      assert_select "thead th", { text: heading, count: 0 }, "#{heading} is a column again"
    end
    assert_select "thead th", text: "Why Eligible"
  end

  test "every summary row has a detail row the toggle beside it actually points at" do
    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    sign_in_as(@event_manager)

    get vehicles_paperwork_path

    assert_response :success
    toggles = css_select("tbody button[data-toggle-dom-id-value]")
    assert_predicate toggles, :any?, "no detail toggles rendered"

    toggles.each do |toggle|
      id = toggle["data-toggle-dom-id-value"]
      assert_equal id, toggle["aria-controls"], "toggle points at #{id} but announces #{toggle["aria-controls"]}"
      assert_select "tr##{id}.table-detail-row", 1, "no detail row for #{id}"
    end
  end

  test "every detail row starts closed" do
    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    sign_in_as(@event_manager)

    get vehicles_paperwork_path

    assert_response :success
    rows = css_select("tr.table-detail-row")

    assert_predicate rows, :any?, "no detail rows rendered"
    rows.each do |row|
      assert_includes row["class"].split, "hidden", "a detail row rendered open"
    end
  end

  test "the collapsed row counts sources and shows Manual or No manual rather than Event Info" do
    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    record_authorization(@prospective, PersonAuthorization::PERSONAL_VEHICLE, year: YEAR,
                         thru: PersonAuthorization::MANUAL)
    sign_in_as(@event_manager)

    get vehicles_paperwork_path

    assert_response :success
    assert_select "button[aria-controls]", text: /1 team/
    assert_select "button[aria-controls]", text: /0 sign-ups/
    assert_select "button[aria-controls]", text: /No manual/
    assert_select "button[aria-controls]", text: /Manual/
    assert_select "button[aria-controls][aria-label*=?]", "is eligible: 1 team"
    assert_no_match(/Event Info/, response.body)
    assert_select "tbody td", text: /Manual:\s*authorized manually/
  end

  test "an empty year says so rather than showing a bare table" do
    sign_in_as(@event_manager)

    get vehicles_paperwork_path

    assert_response :success
    assert_select "table", false
    assert_match(/No one has vehicle paperwork on file/, response.body)
  end

  test "a search that matches no one says so without claiming the year is empty" do
    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    sign_in_as(@event_manager)

    get vehicles_paperwork_path(callsign: "nobodyhasthiscallsign")

    assert_response :success
    assert_match(/matched these filters/, response.body)
  end

  test "a filter narrows the table and offers a chip that drops just that one" do
    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    sign_in_as(@event_manager)

    get vehicles_paperwork_path(mvr_approval: VehiclePaperworkReport::NOT_APPROVED,
                                mvr_team: "Khaki Delegation")

    assert_response :success
    assert_select "a", text: @vehicle_editor.callsign
    assert_select "a", text: /Motor Vehicle Record approval: Not approved/
    assert_select "a", { text: /not_approved/, count: 0 }
    assert_select "a[href*='mvr_team=Khaki']" do |links|
      assert links.any? { |link| link["href"].exclude?("mvr_approval") },
        "the approval chip should drop mvr_approval and keep mvr_team"
    end
  end

  test "the team pickers offer every team on the roster, not just the filtered rows" do
    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    record_authorization(@prospective, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:green_dot_cadre).id)
    sign_in_as(@event_manager)

    get vehicles_paperwork_path(mvr_team: "Khaki Delegation")

    assert_response :success
    assert_select "select[name=mvr_team] option[value='Green Dot Cadre']"
    assert_select "select[name=mvr_team] option[value='Khaki Delegation'][selected]"
  end

  test "every filter the report accepts has a control on the page" do
    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    sign_in_as(@event_manager)

    get vehicles_paperwork_path

    assert_response :success
    VehiclePaperworkReport::FILTER_KEYS.each do |key|
      assert_select "[name=#{key}]", { minimum: 1 }, "no control for the #{key} filter"
    end
  end

  test "both MVR and personal vehicle positions are labelled as granted positions in the detail row" do
    mvr_pos = positions(:khaki_supervisor)
    pvr_pos = positions(:ood_position)
    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_POSITION, entity_id: mvr_pos.id)
    record_authorization(@vehicle_editor, PersonAuthorization::PERSONAL_VEHICLE, year: YEAR,
                         thru: PersonAuthorization::THRU_POSITION, entity_id: pvr_pos.id)
    sign_in_as(@event_manager)

    get vehicles_paperwork_path

    assert_response :success
    assert_select "tbody td", text: /Granted positions:\s*#{Regexp.escape(mvr_pos.title)}/
    assert_select "tbody td", text: /Granted positions:\s*#{Regexp.escape(pvr_pos.title)}/
    assert_no_match(/Signed-up positions/, response.body)
    assert_select "button[aria-controls]", text: /2 positions/
  end

  test "an eligible sign-up renders with its date and a deleted slot renders its id" do
    position = positions(:ood_position)
    slot = Slot.create!(position:,
                        begins: Time.zone.local(YEAR, 8, 26, 18, 45, 0),
                        ends: Time.zone.local(YEAR, 8, 26, 22, 45, 0),
                        max: 10, active: true)
    deleted_slot_id = slot.id + 99_999
    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_SIGNUP, entity_id: slot.id)
    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_SIGNUP, entity_id: deleted_slot_id)
    sign_in_as(@event_manager)

    get vehicles_paperwork_path

    assert_response :success
    assert_select "tbody td", text: /#{Regexp.escape(position.title)}.*Aug 26.*18:45/
    assert_select "tbody td", text: /Sign-up ##{deleted_slot_id}/
  end

  test "a nonsense filter value narrows nothing rather than erroring" do
    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    sign_in_as(@event_manager)

    get vehicles_paperwork_path(mvr_approval: "nonsense", mvr_team: "no such team",
                                view: "a filter that no longer exists")

    assert_response :success
    assert_select "a", { text: @vehicle_editor.callsign, count: 0 }
    assert_match(/matched these filters/, response.body)
  end

  test "a year before the floor falls back to the current year" do
    sign_in_as(@event_manager)

    get vehicles_paperwork_path(year: 1998)

    assert_response :success
    assert_match(/bring a personal one in #{Current.year}/, response.body)
  end

  test "a past year shows its own authorizations with the status-only callout and no Not checked" do
    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    record_authorization(@prospective, PersonAuthorization::MVR_ELIGIBLE, year: YEAR - 1,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:green_dot_cadre).id)
    sign_in_as(@event_manager)

    get vehicles_paperwork_path(year: YEAR - 1)

    assert_response :success
    assert_match(/Status is each person's status now, not in #{YEAR - 1}\./, response.body)
    assert_no_match(/first recorded in 2024/, response.body)
    assert_no_match(/Not checked|Teams not checked/, response.body)
    assert_select "a", text: @prospective.callsign
    assert_select "a", { text: @vehicle_editor.callsign, count: 0 }
    assert_select "tbody td", text: /Green Dot Cadre/
  end

  test "a year before 2024 also notes when teams, positions, and sign-ups were first recorded" do
    record_authorization(@vehicle_editor, PersonAuthorization::ORG_VEHICLE_INSURANCE, year: 2023)
    sign_in_as(@event_manager)

    get vehicles_paperwork_path(year: 2023)

    assert_response :success
    assert_match(/Status is each person's status now, not in 2023\./, response.body)
    assert_match(/Teams, positions, and sign-ups were first recorded in 2024\./, response.body)
  end

  test "the current year carries no past-year warning" do
    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    sign_in_as(@event_manager)

    get vehicles_paperwork_path

    assert_response :success
    assert_no_match(/Status is each person's status now/, response.body)
    assert_no_match(/Not checked/, response.body)
  end

  test "the About This Report card explains every source for every year" do
    question = "Who appears in this report?"
    sign_in_as(@event_manager)

    [YEAR, YEAR - 1].each do |year|
      get vehicles_paperwork_path(year:)

      answer = card_answer(question)
      assert_match(/Signed the Vehicle Use Protocol/, answer)
      assert_match(/Belongs to a team/, answer)
      assert_match(/Holds a position that may request a Motor Vehicle Record or a personal vehicle/, answer)
      assert_match(/Was authorized by hand on Person › Vehicles/, answer)
      assert_no_match(/Event Info/, answer)
    end
  end

  # ------------------------------------------------------------------ csv ----

  test "the export carries every column with Manual and Granted Positions headers" do
    mvr_pos = positions(:khaki_supervisor)
    pvr_pos = positions(:ood_position)
    slot = Slot.create!(position: pvr_pos,
                        begins: Time.zone.local(YEAR, 8, 26, 18, 45, 0),
                        ends: Time.zone.local(YEAR, 8, 26, 22, 45, 0),
                        max: 10, active: true)

    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    record_authorization(@vehicle_editor, PersonAuthorization::PERSONAL_VEHICLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_POSITION, entity_id: mvr_pos.id)
    record_authorization(@vehicle_editor, PersonAuthorization::PERSONAL_VEHICLE, year: YEAR,
                         thru: PersonAuthorization::THRU_POSITION, entity_id: pvr_pos.id)
    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_SIGNUP, entity_id: slot.id)
    record_authorization(@vehicle_editor, PersonAuthorization::PERSONAL_VEHICLE, year: YEAR,
                         thru: PersonAuthorization::MANUAL)
    PersonAgreement.create!(person: @vehicle_editor, agreement_tag: Document::MOTORPOOL_POLICY_TAG, year: YEAR)

    sign_in_as(@event_manager)

    get vehicles_paperwork_path(format: :csv)

    assert_response :success
    assert_equal "text/csv; charset=utf-8", response.media_type + "; charset=" + response.charset

    lines = response.body.split("\n")

    assert_equal 14, Vehicles::PaperworkController::CSV_HEADERS.size
    assert_equal "Callsign,Status,Vehicle Use Protocol,Motor Vehicle Record Approved," \
                 "Motor Vehicle Record Eligible,Motor Vehicle Record Manual," \
                 "Motor Vehicle Record Teams,Motor Vehicle Record Granted Positions," \
                 "Motor Vehicle Record Eligible Sign-Ups,Personal Vehicle Agreement," \
                 "Personal Vehicle Eligible,Personal Vehicle Teams," \
                 "Personal Vehicle Granted Positions,Personal Vehicle Manual",
                 lines.first

    row = lines.find { |line| line.start_with?(@vehicle_editor.callsign) }

    assert_not_nil row, "the eligible ranger should be exported"
    assert_equal "#{@vehicle_editor.callsign},#{@vehicle_editor.status},Y,N,Y,N," \
                 "Khaki Delegation,#{mvr_pos.title},#{pvr_pos.title} 2026-08-26 18:45," \
                 "N,Y,Khaki Delegation,#{pvr_pos.title},Y",
                 row
  end

  test "the export narrows with the filters the reader set" do
    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    record_authorization(@prospective, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:green_dot_cadre).id)
    sign_in_as(@event_manager)

    get vehicles_paperwork_path(format: :csv, mvr_team: "Khaki Delegation")

    assert_response :success

    lines = response.body.split("\n")

    assert_equal 2, lines.size, "headers plus the one Khaki member"
    assert lines.last.start_with?(@vehicle_editor.callsign)
  end

  test "a past year's export carries that year's teams, positions, and deleted-source labels" do
    deleted_slot_id = Slot.maximum(:id).to_i + 99_999
    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR - 1,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR - 1,
                         thru: PersonAuthorization::THRU_SIGNUP, entity_id: deleted_slot_id)
    PersonAgreement.create!(person: @vehicle_editor, agreement_tag: Document::MOTORPOOL_POLICY_TAG, year: YEAR - 1)
    sign_in_as(@event_manager)

    get vehicles_paperwork_path(format: :csv, year: YEAR - 1)

    assert_response :success

    row = response.body.split("\n").find { |line| line.start_with?(@vehicle_editor.callsign) }

    assert_not_nil row
    assert_no_match(/not checked/, response.body)
    assert_equal "#{@vehicle_editor.callsign},#{@vehicle_editor.status},Y,N,Y,N," \
                 "Khaki Delegation,,Sign-up ##{deleted_slot_id},N,N,,,N",
                 row
  end

  test "the export narrows with the search the reader typed" do
    record_authorization(@vehicle_editor, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    sign_in_as(@event_manager)

    get vehicles_paperwork_path(format: :csv, callsign: "nobodyhasthiscallsign")

    assert_response :success
    assert_equal 1, response.body.split("\n").size, "headers only"
  end
end
