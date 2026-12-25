# frozen_string_literal: true

require "test_helper"

class VehiclePaperworkReportTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers
  include AuthorizationTestHelper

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

    @ranger = person(:active_ranger)
    @prospective = person(:prospective_ranger)
  end

  teardown do
    Current.reset
    travel_back
    Rails.cache.clear
  end

  # ------------------------------------------------------------ inclusion ----

  test "a Motor Vehicle Record eligible team authorization lists the person with the team" do
    record_authorization(@ranger, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)

    row = only_row

    assert_equal @ranger.id, row.person.id
    assert_equal ["Khaki Delegation"], row.mvr_teams
    assert_empty row.pvr_teams
    assert row.mvr_eligible?
    assert_not row.pvr_eligible?
  end

  test "a personal vehicle eligible team authorization lists the person with the team" do
    record_authorization(@ranger, PersonAuthorization::PERSONAL_VEHICLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)

    row = only_row

    assert_equal ["Khaki Delegation"], row.pvr_teams
    assert_empty row.mvr_teams
    assert row.pvr_eligible?
    assert_not row.mvr_eligible?
  end

  test "a team granting both types lands in both lists" do
    team_id = teams(:khaki_team).id
    record_authorization(@ranger, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: team_id)
    record_authorization(@ranger, PersonAuthorization::PERSONAL_VEHICLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: team_id)

    row = only_row

    assert_equal ["Khaki Delegation"], row.mvr_teams
    assert_equal ["Khaki Delegation"], row.pvr_teams
  end

  test "a Motor Vehicle Record granted position authorization lists the position" do
    position = positions(:ood_position)
    record_authorization(@ranger, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_POSITION, entity_id: position.id)

    row = only_row

    assert_equal [position.title], row.mvr_positions
    assert_empty row.pvr_positions
    assert_empty row.mvr_signups
    assert row.mvr_eligible?
  end

  test "a personal vehicle granted position authorization lists the position" do
    position = positions(:ood_position)
    record_authorization(@ranger, PersonAuthorization::PERSONAL_VEHICLE, year: YEAR,
                         thru: PersonAuthorization::THRU_POSITION, entity_id: position.id)

    row = only_row

    assert_equal [position.title], row.pvr_positions
    assert_empty row.mvr_positions
    assert row.pvr_eligible?
  end

  test "sign-up authorizations are listed as dated sign-ups ordered earliest first" do
    position = positions(:ood_position)
    later = create_slot(position, day: 11)
    earlier = create_slot(position, day: 10)
    record_authorization(@ranger, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_SIGNUP, entity_id: later.id)
    record_authorization(@ranger, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_SIGNUP, entity_id: earlier.id)

    row = only_row

    assert_equal [position.title, position.title], row.mvr_signups.map(&:position_title)
    assert row.mvr_eligible?
    assert_equal [10, 11], row.mvr_signups.map { |signup| signup.begins.day }
  end

  test "deleted teams, positions, and slots fall back to numbered labels" do
    missing_team = Team.maximum(:id).to_i + 99_999
    missing_position = Position.maximum(:id).to_i + 99_999
    missing_slot = Slot.maximum(:id).to_i + 99_999

    record_authorization(@ranger, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: missing_team)
    record_authorization(@ranger, PersonAuthorization::PERSONAL_VEHICLE, year: YEAR,
                         thru: PersonAuthorization::THRU_POSITION, entity_id: missing_position)
    record_authorization(@ranger, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_SIGNUP, entity_id: missing_slot)

    row = only_row

    assert_equal ["Team ##{missing_team}"], row.mvr_teams
    assert_equal ["Position ##{missing_position}"], row.pvr_positions
    assert_equal ["Sign-up ##{missing_slot}"], row.mvr_signups.map(&:position_title)
    assert_nil row.mvr_signups.first.begins
  end

  test "each manual or automatic authorization and motorpool signature on its own puts a person on the list" do
    [
      [PersonAuthorization::ORG_VEHICLE_INSURANCE, PersonAuthorization::MANUAL],
      [PersonAuthorization::ORG_VEHICLE_INSURANCE, PersonAuthorization::AUTOMATIC],
      [PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::MANUAL],
      [PersonAuthorization::PERSONAL_VEHICLE, PersonAuthorization::MANUAL]
    ].each do |type, thru|
      PersonAuthorization.delete_all
      PersonAgreement.delete_all
      record_authorization(@ranger, type, year: YEAR, thru:)

      rows = VehiclePaperworkReport.for_year(YEAR).rows

      assert_equal 1, rows.size, "#{type}/#{thru} should list the person"
      assert_empty rows.first.mvr_teams
      assert_empty rows.first.mvr_signups
    end

    PersonAuthorization.delete_all
    PersonAgreement.delete_all
    PersonAgreement.create!(person: @ranger, agreement_tag: Document::MOTORPOOL_POLICY_TAG, year: YEAR)

    rows = VehiclePaperworkReport.for_year(YEAR).rows

    assert_equal 1, rows.size, "motorpool-policy signature should list the person"
    assert rows.first.signed_vup
  end

  test "authorizations from another year are not read" do
    record_authorization(@ranger, PersonAuthorization::ORG_VEHICLE_INSURANCE, year: YEAR - 1)
    record_authorization(@ranger, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)

    row = only_row

    assert_not row.record_approved
  end

  test "a past year reads its own authorization rows rather than today's live teams or positions" do
    # Today's live team and current-year authorization differ from YEAR - 1's rows.
    teams(:khaki_team).update!(mvr_eligible: true, pvr_eligible: true)
    record_authorization(@ranger, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    record_authorization(@prospective, PersonAuthorization::MVR_ELIGIBLE, year: YEAR - 1,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:green_dot_cadre).id)
    record_authorization(@prospective, PersonAuthorization::PERSONAL_VEHICLE, year: YEAR - 1,
                         thru: PersonAuthorization::THRU_POSITION, entity_id: positions(:ood_position).id)

    past = VehiclePaperworkReport.for_year(YEAR - 1)

    assert_not past.respond_to?(:memberships_checked?)
    assert_equal [@prospective.id], past.rows.map { |row| row.person.id }
    assert_equal ["Green Dot Cadre"], past.rows.first.mvr_teams
    assert_equal [positions(:ood_position).title], past.rows.first.pvr_positions
    assert_equal ["Green Dot Cadre"], past.mvr_team_options
    assert_equal [positions(:ood_position).title], past.pvr_position_options
    assert past.rows.first.mvr_eligible?
    assert past.rows.first.pvr_eligible?
  end

  test "rows are sorted by callsign regardless of case" do
    record_authorization(@ranger, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    record_authorization(@prospective, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:green_dot_cadre).id)
    @ranger.update_columns(callsign: "zebra")
    @prospective.update_columns(callsign: "Aardvark")

    assert_equal ["Aardvark", "zebra"], VehiclePaperworkReport.for_year(YEAR).rows.map(&:callsign)
  end

  # --------------------------------------------------------------- derived ----

  test "manual authorizations alone make someone eligible" do
    record_authorization(@ranger, PersonAuthorization::MVR_ELIGIBLE, year: YEAR)
    record_authorization(@ranger, PersonAuthorization::PERSONAL_VEHICLE, year: YEAR)

    row = only_row

    assert row.mvr_manual
    assert row.pvr_manual
    assert row.mvr_eligible?
    assert row.pvr_eligible?
  end

  test "the protocol and an approved record are not by themselves eligibility" do
    PersonAgreement.create!(person: @ranger, agreement_tag: Document::MOTORPOOL_POLICY_TAG, year: YEAR)
    record_authorization(@ranger, PersonAuthorization::ORG_VEHICLE_INSURANCE, year: YEAR)

    row = only_row

    assert row.signed_vup
    assert row.record_approved
    assert_not row.mvr_eligible?, "signing the protocol is not eligibility"
    assert_not row.pvr_eligible?
  end

  test "signing the personal vehicle agreement is not by itself a reason to be listed" do
    PersonAgreement.create!(person: @ranger, agreement_tag: Document::PERSONAL_VEHICLE_AGREEMENT_TAG, year: YEAR)

    assert_empty VehiclePaperworkReport.for_year(YEAR).rows
  end

  # ------------------------------------------------------- filters & counts ----

  test "the approval filters keep each side of the yes/no split" do
    record_authorization(@ranger, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    record_authorization(@prospective, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:green_dot_cadre).id)
    record_authorization(@ranger, PersonAuthorization::ORG_VEHICLE_INSURANCE, year: YEAR)
    PersonAgreement.create!(person: @ranger, agreement_tag: Document::PERSONAL_VEHICLE_AGREEMENT_TAG, year: YEAR)

    approved = VehiclePaperworkReport.for_year(YEAR, mvr_approval: VehiclePaperworkReport::APPROVED)
    unapproved = VehiclePaperworkReport.for_year(YEAR, mvr_approval: VehiclePaperworkReport::NOT_APPROVED)
    signed = VehiclePaperworkReport.for_year(YEAR, pvr_approval: VehiclePaperworkReport::APPROVED)

    assert_equal [@ranger.id], approved.rows.map { |row| row.person.id }
    assert_equal [@prospective.id], unapproved.rows.map { |row| row.person.id }
    assert_equal [@ranger.id], signed.rows.map { |row| row.person.id }
  end

  test "the eligibility filters keep each side of the yes/no split" do
    record_authorization(@ranger, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    record_authorization(@prospective, PersonAuthorization::PERSONAL_VEHICLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:green_dot_cadre).id)

    mvr = VehiclePaperworkReport.for_year(YEAR, mvr_eligible: VehiclePaperworkReport::ELIGIBLE)
    not_mvr = VehiclePaperworkReport.for_year(YEAR, mvr_eligible: VehiclePaperworkReport::NOT_ELIGIBLE)
    pvr = VehiclePaperworkReport.for_year(YEAR, pvr_eligible: VehiclePaperworkReport::ELIGIBLE)

    assert_equal [@ranger.id], mvr.rows.map { |row| row.person.id }
    assert_equal [@prospective.id], not_mvr.rows.map { |row| row.person.id }
    assert_equal [@prospective.id], pvr.rows.map { |row| row.person.id }
  end

  test "the team and position filters narrow to one title" do
    position = positions(:ood_position)
    record_authorization(@ranger, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    record_authorization(@prospective, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:green_dot_cadre).id)
    record_authorization(@ranger, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_POSITION, entity_id: position.id)

    by_team = VehiclePaperworkReport.for_year(YEAR, mvr_team: "Khaki Delegation")
    by_position = VehiclePaperworkReport.for_year(YEAR, mvr_position: position.title)

    assert_equal [@ranger.id], by_team.rows.map { |row| row.person.id }
    assert_equal [@ranger.id], by_position.rows.map { |row| row.person.id }
  end

  test "filters combine, each narrowing what the last one left" do
    record_authorization(@ranger, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    record_authorization(@prospective, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:green_dot_cadre).id)
    record_authorization(@ranger, PersonAuthorization::ORG_VEHICLE_INSURANCE, year: YEAR)

    result = VehiclePaperworkReport.for_year(YEAR,
                                             mvr_team: "Khaki Delegation",
                                             mvr_approval: VehiclePaperworkReport::NOT_APPROVED)

    assert_empty result.rows, "the Khaki member is the one WITH an approved record"
    assert_equal 2, result.total_count
  end

  test "the all sentinel narrows nothing" do
    record_authorization(@ranger, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    record_authorization(@prospective, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:green_dot_cadre).id)

    result = VehiclePaperworkReport.for_year(YEAR,
                                             mvr_approval: VehiclePaperworkReport::ALL,
                                             mvr_team: VehiclePaperworkReport::ALL)

    assert_equal 2, result.rows.size
  end

  test "the picker options come from the whole roster, not the filtered rows" do
    record_authorization(@ranger, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    record_authorization(@prospective, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:green_dot_cadre).id)
    record_authorization(@prospective, PersonAuthorization::PERSONAL_VEHICLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:green_dot_cadre).id)

    result = VehiclePaperworkReport.for_year(YEAR, mvr_team: "Khaki Delegation")

    assert_equal 1, result.rows.size
    assert_equal ["Green Dot Cadre", "Khaki Delegation"], result.mvr_team_options
    assert_equal ["Green Dot Cadre"], result.pvr_team_options
  end

  test "callsign search matches on a fragment, ignoring case" do
    record_authorization(@ranger, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    record_authorization(@prospective, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:green_dot_cadre).id)

    rows = VehiclePaperworkReport.for_year(YEAR, callsign: @ranger.callsign[1, 3].upcase).rows

    assert_equal [@ranger.id], rows.map { |row| row.person.id }
  end

  test "the counts describe the whole year, not the filtered rows" do
    record_authorization(@ranger, PersonAuthorization::MVR_ELIGIBLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    record_authorization(@prospective, PersonAuthorization::PERSONAL_VEHICLE, year: YEAR,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:green_dot_cadre).id)
    record_authorization(@ranger, PersonAuthorization::ORG_VEHICLE_INSURANCE, year: YEAR)
    PersonAgreement.create!(person: @ranger, agreement_tag: Document::MOTORPOOL_POLICY_TAG, year: YEAR)
    PersonAgreement.create!(person: @ranger, agreement_tag: Document::PERSONAL_VEHICLE_AGREEMENT_TAG, year: YEAR)

    result = VehiclePaperworkReport.for_year(YEAR, pvr_eligible: VehiclePaperworkReport::ELIGIBLE)

    assert_equal 1, result.rows.size
    assert_equal 2, result.total_count
    assert_equal 1, result.vup_count
    assert_equal 1, result.record_approved_count
    assert_equal 1, result.pvr_approved_count
    assert_equal 1, result.mvr_eligible_count
    assert_equal 1, result.pvr_eligible_count
  end

  test "an empty year reports itself as empty" do
    result = VehiclePaperworkReport.for_year(YEAR)

    assert_predicate result, :empty_year?
    assert_not result.any?
  end

  private

  def only_row
    rows = VehiclePaperworkReport.for_year(YEAR).rows
    assert_equal 1, rows.size
    rows.first
  end

  def create_slot(position, day:, year: YEAR)
    Slot.create!(position:,
                 begins: Time.zone.local(year, 8, day, 18, 45, 0),
                 ends: Time.zone.local(year, 8, day, 22, 45, 0),
                 max: 10,
                 active: true)
  end
end
