# frozen_string_literal: true

require "test_helper"

# rubocop:disable Metrics/ClassLength
class Person::VehiclesControllerTest < ActionDispatch::IntegrationTest
  include AgreementTestHelper
  include AuthenticationTestHelper
  include AuthorizationTestHelper
  include ActiveSupport::Testing::TimeHelpers

  setup do
    travel_to Time.zone.local(2026, 4, 16, 12, 0, 0)
    Rails.cache.clear
    Current.reset

    @target = person(:active_ranger)
    @admin = person(:auditor_ranger)
    @vehicle_manager = person(:echelon_ranger)
    @viewer = person(:ranger_with_custom_gender)
    @past_year = Current.year - 1

    ensure_role(Role::ADMIN, "Admin")
    ensure_role(Role::VEHICLE_MANAGEMENT, "Vehicle Management")
    ensure_role(Role::MENTOR_INTERFACE, "Mentor")
    ensure_role(Role::EVENT_MANAGEMENT, "Event Management")

    grant_role(@admin, Role::ADMIN)
    grant_role(@vehicle_manager, Role::EVENT_MANAGEMENT)
    grant_role(@vehicle_manager, Role::VEHICLE_MANAGEMENT)
    grant_role(@viewer, Role::MENTOR_INTERFACE)

    Current.person = @admin
    PersonEvent.where(person_id: @target.id).delete_all
    PersonAgreement.where(person_id: @target.id).delete_all
    PersonAuthorization.where(person_id: @target.id).delete_all
    PersonPosition.where(person_id: @target.id).delete_all
    @target.update!(vehicle_blacklisted: false)
  end

  teardown do
    Current.reset
    travel_back
    Rails.cache.clear
  end

  test "admin current-year page shows authorization cards, dashboard steps form, agreements, and blacklist" do
    record_agreement(@target, Document::MOTORPOOL_POLICY_TAG, year: Current.year)
    sign_in_as(@admin)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    assert_select "body", text: /Driving Privileges/i
    assert_select "button[aria-controls=page-about]", text: /How This Page Works/
    assert_select "dialog#page-about", text: /valid Burning Man driving permit/
    assert_select "dialog#page-about", text: /sign-up-eligible position/
    assert_select "dialog#page-about dt", text: "Why authorize someone who is already authorized automatically?"
    assert_select "dialog#page-about dd", text: /Personal Vehicle Requests can always be authorized this way\./

    assert_select "input[name='person_event[org_vehicle_insurance]']", count: 0
    assert_select "input[name='person_event[mvr_eligible]']", count: 0
    assert_select "input[name='person_event[may_request_stickers]']", count: 0
    assert_select "input[type='submit'][value='Save MVR Flags']", count: 0
    assert_select "input[type='submit'][value='Save PVR Flags']", count: 0

    approved = section_for(PersonAuthorization::ORG_VEHICLE_INSURANCE)
    assert_equal "Not authorized", section_badge(PersonAuthorization::ORG_VEHICLE_INSURANCE)
    assert_includes approved.text, "None"
    assert_equal ["Authorize"], section_buttons(PersonAuthorization::ORG_VEHICLE_INSURANCE)

    mvr = section_for(PersonAuthorization::MVR_ELIGIBLE)
    assert_equal "Not authorized", section_badge(PersonAuthorization::MVR_ELIGIBLE)
    assert_includes mvr.text, "No team or position held grants this."
    assert_includes mvr.text, "Holds no position that needs a sign-up."
    assert_equal ["Authorize"], section_buttons(PersonAuthorization::MVR_ELIGIBLE)

    pvr = section_for(PersonAuthorization::PERSONAL_VEHICLE)
    assert_equal "Not authorized", section_badge(PersonAuthorization::PERSONAL_VEHICLE)
    assert_includes pvr.text, "No team or position held grants this."
    assert_includes pvr.text, "No position grants this through a sign-up."
    assert_equal ["Authorize"], section_buttons(PersonAuthorization::PERSONAL_VEHICLE)

    assert_select "input[name='person_event[ignore_mvr]'][type='checkbox']", count: 1
    assert_select "input[name='person_event[ignore_pvr]'][type='checkbox']", count: 1
    assert_select "input[type='submit'][value='Save Dashboard Steps']", count: 1
    assert_select "input[name='person[vehicle_blacklisted]'][type='checkbox']", count: 1
    assert_select "input[type='submit'][value='Save Blacklist']", count: 1

    assert_select "main", text: /#{Current.year} Vehicle Agreements/
    assert_equal [["Personal Vehicle Agreement", "Not signed", "—", "—"],
                  ["Vehicle Use Protocol", "Signed", "—", "—"]], agreement_rows
    assert_select "a[href=?]", person_agreements_path(@target, year: Current.year), text: "View Agreements"
  end

  test "automatic teams and positions show names only without date or authorizer" do
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id,
                         authorized_at: Time.zone.local(2026, 4, 3, 11, 0, 0),
                         authorized_by_id: @admin.id)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:green_dot_cadre).id,
                         authorized_at: Time.zone.local(2026, 4, 4, 12, 0, 0),
                         authorized_by_id: @target.id)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE,
                         thru: PersonAuthorization::THRU_POSITION, entity_id: positions(:khaki_supervisor).id,
                         authorized_at: Time.zone.local(2026, 4, 5, 13, 0, 0),
                         authorized_by_id: @admin.id)
    record_authorization(@target, PersonAuthorization::PERSONAL_VEHICLE,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id,
                         authorized_at: Time.zone.local(2026, 4, 6, 14, 0, 0),
                         authorized_by_id: @admin.id)
    sign_in_as(@admin)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    mvr = section_for(PersonAuthorization::MVR_ELIGIBLE)
    assert_equal "Authorized", section_badge(PersonAuthorization::MVR_ELIGIBLE)
    assert_select "#authorization-#{PersonAuthorization::MVR_ELIGIBLE} h3", text: "Automatic Through Teams", count: 1
    assert_select "#authorization-#{PersonAuthorization::MVR_ELIGIBLE} h3", text: "Automatic Through Positions", count: 1
    assert_select "#authorization-#{PersonAuthorization::MVR_ELIGIBLE} h3", text: "Automatic", count: 0

    mvr_lists = mvr.css("ul.columns-2").map { |ul| ul.css("li").map { |li| li.text.squish } }
    assert_equal [
      [teams(:green_dot_cadre).title, teams(:khaki_team).title].sort_by(&:downcase),
      [positions(:khaki_supervisor).title]
    ], mvr_lists
    assert_no_match(/2026|Apr|11:00|12:00|13:00|#{Regexp.escape(@admin.callsign)}|Self/, mvr.text)

    pvr = section_for(PersonAuthorization::PERSONAL_VEHICLE)
    assert_select "#authorization-#{PersonAuthorization::PERSONAL_VEHICLE} h3", text: "Automatic Through Teams", count: 1
    assert_select "#authorization-#{PersonAuthorization::PERSONAL_VEHICLE} h3", text: "Automatic Through Positions", count: 0
    assert_no_match(/2026|Apr|14:00|#{Regexp.escape(@admin.callsign)}/, pvr.text)
  end

  test "held sign-up position without shift stays Not authorized; sign-up shift authorizes with shift, date, and person" do
    signed_pos = positions(:ood_position)
    unsigned_pos = positions(:khaki_supervisor)
    signed_pos.update_columns(active: true, mvr_signup_eligible: true)
    unsigned_pos.update_columns(active: true, mvr_signup_eligible: true)
    PersonPosition.create!(person_id: @target.id, position_id: signed_pos.id)
    PersonPosition.create!(person_id: @target.id, position_id: unsigned_pos.id)
    sign_in_as(@admin)

    # Holding sign-up positions alone does not authorize the person.
    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    mvr = section_for(PersonAuthorization::MVR_ELIGIBLE)
    assert_equal "Not authorized", section_badge(PersonAuthorization::MVR_ELIGIBLE)
    assert_equal ["Authorize"], section_buttons(PersonAuthorization::MVR_ELIGIBLE)
    assert_includes mvr.text, signed_pos.title
    assert_includes mvr.text, unsigned_pos.title
    assert_select "#authorization-#{PersonAuthorization::MVR_ELIGIBLE} li", text: /#{Regexp.escape(unsigned_pos.title)}.*Not signed up/m
    assert_no_match(/shift, authorized/, mvr.text)

    # Adding sign-up shifts authorizes the person and lists shifts ordered by start.
    later_slot = Slot.create!(position: signed_pos,
                              begins: Time.zone.local(2026, 9, 9, 9, 0, 0),
                              ends: Time.zone.local(2026, 9, 9, 15, 0, 0),
                              max: 10, active: true)
    earlier_slot = Slot.create!(position: signed_pos,
                                begins: Time.zone.local(2026, 9, 8, 9, 0, 0),
                                ends: Time.zone.local(2026, 9, 8, 15, 0, 0),
                                max: 10, active: true)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE,
                         thru: PersonAuthorization::THRU_SIGNUP, entity_id: later_slot.id,
                         authorized_at: Time.zone.local(2026, 8, 2, 8, 15, 0),
                         authorized_by_id: @admin.id)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE,
                         thru: PersonAuthorization::THRU_SIGNUP, entity_id: earlier_slot.id,
                         authorized_at: Time.zone.local(2026, 7, 11, 19, 42, 0),
                         authorized_by_id: @target.id)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    mvr = section_for(PersonAuthorization::MVR_ELIGIBLE)
    assert_equal "Authorized", section_badge(PersonAuthorization::MVR_ELIGIBLE)
    assert_equal [], section_buttons(PersonAuthorization::MVR_ELIGIBLE)

    signup_items = mvr.css("ul.space-y-1 li").map { |li| li.text.squish }
    expected_signed = "#{signed_pos.title} " \
                      "Tue Sep 8 @ 09:00 shift, authorized Sat Jul 11, 2026 @ 19:42 by Self " \
                      "Wed Sep 9 @ 09:00 shift, authorized Sun Aug 2, 2026 @ 08:15 by #{@admin.callsign}"
    expected_unsigned = "#{unsigned_pos.title} Not signed up"
    assert_equal [expected_signed, expected_unsigned].sort_by(&:downcase), signup_items
    assert_select "#authorization-#{PersonAuthorization::MVR_ELIGIBLE} a[href=?]", person_path(@admin),
                  text: @admin.callsign
  end

  test "inactive sign-up position is not listed" do
    inactive_pos = positions(:non_eligible_position)
    inactive_pos.update_columns(active: false, mvr_signup_eligible: true)
    PersonPosition.create!(person_id: @target.id, position_id: inactive_pos.id)
    sign_in_as(@admin)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    mvr = section_for(PersonAuthorization::MVR_ELIGIBLE)
    assert_equal "Not authorized", section_badge(PersonAuthorization::MVR_ELIGIBLE)
    assert_not_includes mvr.text, inactive_pos.title
    assert_includes mvr.text, "Holds no position that needs a sign-up."
  end

  test "personal vehicle shows Authorize when empty, team-authorized, or position-authorized, and adds manual while keeping team" do
    sign_in_as(@admin)

    # Empty: Authorize shows.
    get person_vehicles_path(@target, year: Current.year)
    assert_equal "Not authorized", section_badge(PersonAuthorization::PERSONAL_VEHICLE)
    assert_equal ["Authorize"], section_buttons(PersonAuthorization::PERSONAL_VEHICLE)

    # Team authorizes: badge is Authorized, Authorize still shows.
    team = teams(:khaki_team)
    record_authorization(@target, PersonAuthorization::PERSONAL_VEHICLE,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: team.id)
    get person_vehicles_path(@target, year: Current.year)
    assert_equal "Authorized", section_badge(PersonAuthorization::PERSONAL_VEHICLE)
    assert_equal ["Authorize"], section_buttons(PersonAuthorization::PERSONAL_VEHICLE)

    # Pressing Authorize adds the manual row and keeps the team's row.
    patch update_authorization_person_vehicles_path(@target, year: Current.year), params: {
      authorizations: { PersonAuthorization::PERSONAL_VEHICLE => "1" }
    }
    assert_redirected_to person_vehicles_path(@target, year: Current.year)
    assert PersonAuthorization.exists?(person_id: @target.id, year: Current.year,
                                       authorization_type: PersonAuthorization::PERSONAL_VEHICLE,
                                       authorized_thru: PersonAuthorization::MANUAL)
    assert PersonAuthorization.exists?(person_id: @target.id, year: Current.year,
                                       authorization_type: PersonAuthorization::PERSONAL_VEHICLE,
                                       authorized_thru: PersonAuthorization::THRU_TEAM, entity_id: team.id)

    # With a manual row, Delete Authorization shows instead of Authorize.
    get person_vehicles_path(@target, year: Current.year)
    assert_equal ["Delete Authorization"], section_buttons(PersonAuthorization::PERSONAL_VEHICLE)

    # Position only: Authorize shows again.
    PersonAuthorization.where(person_id: @target.id, authorization_type: PersonAuthorization::PERSONAL_VEHICLE).delete_all
    record_authorization(@target, PersonAuthorization::PERSONAL_VEHICLE,
                         thru: PersonAuthorization::THRU_POSITION, entity_id: positions(:khaki_supervisor).id)
    get person_vehicles_path(@target, year: Current.year)
    assert_equal "Authorized", section_badge(PersonAuthorization::PERSONAL_VEHICLE)
    assert_equal ["Authorize"], section_buttons(PersonAuthorization::PERSONAL_VEHICLE)
  end

  test "Motor Vehicle Record request hides Authorize when authorized by team, position, or sign-up" do
    sign_in_as(@admin)

    slot = Slot.create!(position: positions(:ood_position),
                        begins: Time.zone.local(2026, 8, 26, 18, 45, 0),
                        ends: Time.zone.local(2026, 8, 26, 22, 45, 0),
                        max: 10, active: true)

    [
      [PersonAuthorization::THRU_TEAM, teams(:khaki_team).id],
      [PersonAuthorization::THRU_POSITION, positions(:khaki_supervisor).id],
      [PersonAuthorization::THRU_SIGNUP, slot.id]
    ].each do |thru, entity_id|
      PersonAuthorization.where(person_id: @target.id, authorization_type: PersonAuthorization::MVR_ELIGIBLE).delete_all
      record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, thru:, entity_id:)

      get person_vehicles_path(@target, year: Current.year)

      assert_response :success
      assert_equal "Authorized", section_badge(PersonAuthorization::MVR_ELIGIBLE), "expected Authorized for #{thru}"
      assert_equal [], section_buttons(PersonAuthorization::MVR_ELIGIBLE), "expected no button for #{thru}"
    end
  end

  test "renders imported automatic record, deleted sources and authorizer, Self, nightly sync rows, and manual dashes" do
    deleted_person_id = Person.maximum(:id).to_i + 99_999
    deleted_team_id = Team.maximum(:id).to_i + 99_999
    deleted_position_id = Position.maximum(:id).to_i + 99_999
    deleted_slot_id = Slot.maximum(:id).to_i + 99_999

    slot_dated = Slot.create!(position: positions(:ood_position),
                              begins: Time.zone.local(2026, 8, 26, 18, 45, 0),
                              ends: Time.zone.local(2026, 8, 26, 22, 45, 0),
                              max: 10, active: true)
    slot_undated = Slot.create!(position: positions(:ood_position),
                                begins: Time.zone.local(2026, 8, 27, 10, 0, 0),
                                ends: Time.zone.local(2026, 8, 27, 14, 0, 0),
                                max: 10, active: true)

    # First verify imported (automatic) alone on Motor Vehicle Record Approved: Authorized, no None, no buttons.
    record_authorization(@target, PersonAuthorization::ORG_VEHICLE_INSURANCE,
                         thru: PersonAuthorization::AUTOMATIC,
                         authorized_at: Time.zone.local(2026, 4, 1, 8, 0, 0),
                         authorized_by_id: nil)
    sign_in_as(@admin)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    approved = section_for(PersonAuthorization::ORG_VEHICLE_INSURANCE)
    assert_equal "Authorized", section_badge(PersonAuthorization::ORG_VEHICLE_INSURANCE)
    assert_includes approved.text.squish, "Automatic import, Wed Apr 1, 2026 @ 08:00"
    assert_not_includes approved.text, "None"
    assert_equal [], section_buttons(PersonAuthorization::ORG_VEHICLE_INSURANCE)

    # Add manual with no date or person on ORG_VEHICLE_INSURANCE, plus deleted/sync/Self rows on MVR & PVR.
    record_authorization(@target, PersonAuthorization::ORG_VEHICLE_INSURANCE,
                         thru: PersonAuthorization::MANUAL,
                         authorized_at: nil,
                         authorized_by_id: nil)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE,
                         thru: PersonAuthorization::MANUAL,
                         authorized_at: Time.zone.local(2026, 4, 2, 10, 15, 0),
                         authorized_by_id: deleted_person_id)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: deleted_team_id)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE,
                         thru: PersonAuthorization::THRU_POSITION, entity_id: deleted_position_id)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE,
                         thru: PersonAuthorization::THRU_SIGNUP, entity_id: slot_dated.id,
                         authorized_at: Time.zone.local(2026, 4, 6, 14, 0, 0),
                         authorized_by_id: nil)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE,
                         thru: PersonAuthorization::THRU_SIGNUP, entity_id: slot_undated.id,
                         authorized_at: nil,
                         authorized_by_id: nil)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE,
                         thru: PersonAuthorization::THRU_SIGNUP, entity_id: deleted_slot_id,
                         authorized_at: Time.zone.local(2026, 4, 7, 15, 0, 0),
                         authorized_by_id: @target.id)
    record_authorization(@target, PersonAuthorization::PERSONAL_VEHICLE,
                         thru: PersonAuthorization::THRU_POSITION, entity_id: deleted_position_id)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    approved = section_for(PersonAuthorization::ORG_VEHICLE_INSURANCE)
    assert_includes approved.text.squish, "— by —"
    assert_includes approved.text.squish, "Automatic import, Wed Apr 1, 2026 @ 08:00"
    assert_equal ["Delete Authorization"], section_buttons(PersonAuthorization::ORG_VEHICLE_INSURANCE)

    mvr = section_for(PersonAuthorization::MVR_ELIGIBLE)
    mvr_text = mvr.text.squish
    assert_includes mvr_text, "Thu Apr 2, 2026 @ 10:15 by Deleted ##{deleted_person_id}"
    assert_includes mvr_text, "Team ##{deleted_team_id}"
    assert_includes mvr_text, "Position ##{deleted_position_id}"
    assert_includes mvr_text, "Wed Aug 26 @ 18:45 shift, authorized automatically Mon Apr 6, 2026 @ 14:00"
    assert_not_includes mvr_text, "authorized automatically Mon Apr 6, 2026 @ 14:00 by"
    assert_includes mvr_text, "Thu Aug 27 @ 10:00 shift, authorized automatically"
    assert_includes mvr_text, "Sign-up ##{deleted_slot_id} Authorized Tue Apr 7, 2026 @ 15:00 by Self"

    pvr = section_for(PersonAuthorization::PERSONAL_VEHICLE)
    assert_includes pvr.text.squish, "Position ##{deleted_position_id}"
  end

  test "delete confirm lists remaining teams, positions, and signed-up positions once, omitting unsigned held positions" do
    team = teams(:khaki_team)
    position = positions(:khaki_supervisor)
    signup_position = positions(:ood_position)
    unsigned_position = positions(:mentor_lead)
    unsigned_position.update_columns(active: true, mvr_signup_eligible: true)
    PersonPosition.create!(person_id: @target.id, position_id: unsigned_position.id)

    slot_a = Slot.create!(position: signup_position,
                          begins: Time.zone.local(2026, 8, 26, 18, 0, 0),
                          ends: Time.zone.local(2026, 8, 26, 22, 0, 0),
                          max: 10, active: true)
    slot_b = Slot.create!(position: signup_position,
                          begins: Time.zone.local(2026, 8, 27, 18, 0, 0),
                          ends: Time.zone.local(2026, 8, 27, 22, 0, 0),
                          max: 10, active: true)

    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, thru: PersonAuthorization::MANUAL,
                         authorized_by_id: @admin.id)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, thru: PersonAuthorization::THRU_TEAM,
                         entity_id: team.id)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, thru: PersonAuthorization::THRU_POSITION,
                         entity_id: position.id)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, thru: PersonAuthorization::THRU_SIGNUP,
                         entity_id: slot_a.id)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, thru: PersonAuthorization::THRU_SIGNUP,
                         entity_id: slot_b.id)
    record_authorization(@target, PersonAuthorization::PERSONAL_VEHICLE, thru: PersonAuthorization::MANUAL,
                         authorized_by_id: @admin.id)
    sign_in_as(@admin)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    mvr_delete_url = update_authorization_person_vehicles_path(
      @target, year: Current.year, authorizations: { PersonAuthorization::MVR_ELIGIBLE => "0" }
    )
    mvr_delete = css_select("#authorization-#{PersonAuthorization::MVR_ELIGIBLE} a[href='#{mvr_delete_url}'][data-turbo-method='patch']").first
    assert_not_nil mvr_delete
    assert_equal "Delete Authorization", mvr_delete.text.strip
    expected_others = [team.title, position.title, signup_position.title].to_sentence
    assert_includes mvr_delete["data-turbo-confirm"],
                    "Delete #{@target.callsign}&#39;s May Submit a Motor Vehicle Record Request authorization? " \
                    "This cannot be undone. It stays authorized through #{expected_others}."
    assert_not_includes mvr_delete["data-turbo-confirm"], unsigned_position.title
    assert_includes mvr_delete["data-turbo-confirm"], "btn-error"

    pvr_delete_url = update_authorization_person_vehicles_path(
      @target, year: Current.year, authorizations: { PersonAuthorization::PERSONAL_VEHICLE => "0" }
    )
    pvr_delete = css_select("#authorization-#{PersonAuthorization::PERSONAL_VEHICLE} a[href='#{pvr_delete_url}'][data-turbo-method='patch']").first
    assert_not_nil pvr_delete
    assert_includes pvr_delete["data-turbo-confirm"],
                    "Delete #{@target.callsign}&#39;s May Submit a Personal Vehicle Request authorization? " \
                    "This cannot be undone."
    assert_not_includes pvr_delete["data-turbo-confirm"], "stays authorized"

    # Deleting the manual row leaves the team row intact.
    patch update_authorization_person_vehicles_path(@target, year: Current.year), params: {
      authorizations: { PersonAuthorization::MVR_ELIGIBLE => "0" }
    }
    assert_redirected_to person_vehicles_path(@target, year: Current.year)
    assert_not PersonAuthorization.exists?(person_id: @target.id, year: Current.year,
                                           authorization_type: PersonAuthorization::MVR_ELIGIBLE,
                                           authorized_thru: PersonAuthorization::MANUAL)
    assert PersonAuthorization.exists?(person_id: @target.id, year: Current.year,
                                       authorization_type: PersonAuthorization::MVR_ELIGIBLE,
                                       authorized_thru: PersonAuthorization::THRU_TEAM, entity_id: team.id)
  end

  test "page query count does not grow with the number of authorization rows or held sign-up positions" do
    sign_in_as(@admin)

    held_a = positions(:mentor_lead)
    held_b = positions(:training_lead)
    held_a.update_columns(active: true, mvr_signup_eligible: true)
    held_b.update_columns(active: true, mvr_signup_eligible: true)
    PersonPosition.create!(person_id: @target.id, position_id: held_a.id)

    slot_a = Slot.create!(position: positions(:ood_position),
                          begins: Time.zone.local(2026, 8, 26, 18, 0, 0),
                          ends: Time.zone.local(2026, 8, 26, 22, 0, 0),
                          max: 10, active: true)
    slot_b = Slot.create!(position: positions(:khaki_supervisor),
                          begins: Time.zone.local(2026, 8, 27, 18, 0, 0),
                          ends: Time.zone.local(2026, 8, 27, 22, 0, 0),
                          max: 10, active: true)

    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, thru: PersonAuthorization::THRU_TEAM,
                         entity_id: teams(:khaki_team).id, authorized_by_id: @admin.id)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, thru: PersonAuthorization::THRU_POSITION,
                         entity_id: positions(:khaki_supervisor).id, authorized_by_id: @admin.id)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, thru: PersonAuthorization::THRU_SIGNUP,
                         entity_id: slot_a.id, authorized_by_id: @admin.id)

    # Warm any one-time caches before counting.
    get person_vehicles_path(@target, year: Current.year)
    queries_for_three = count_queries { get person_vehicles_path(@target, year: Current.year) }

    PersonPosition.create!(person_id: @target.id, position_id: held_b.id)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, thru: PersonAuthorization::THRU_TEAM,
                         entity_id: teams(:green_dot_cadre).id, authorized_by_id: @vehicle_manager.id)
    record_authorization(@target, PersonAuthorization::PERSONAL_VEHICLE, thru: PersonAuthorization::THRU_POSITION,
                         entity_id: positions(:ood_position).id, authorized_by_id: @viewer.id)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, thru: PersonAuthorization::THRU_SIGNUP,
                         entity_id: slot_b.id, authorized_by_id: @target.id)
    record_authorization(@target, PersonAuthorization::ORG_VEHICLE_INSURANCE, thru: PersonAuthorization::MANUAL,
                         authorized_by_id: @admin.id)

    queries_for_seven = count_queries { get person_vehicles_path(@target, year: Current.year) }

    assert_equal queries_for_three, queries_for_seven
  end

  test "a signed agreement says when it was signed and by whom, an unsigned one does not" do
    record_agreement(@target, Document::MOTORPOOL_POLICY_TAG, year: Current.year,
                     signed_at: Time.zone.local(2026, 4, 2, 19, 30, 0), signed_by_id: @target.id)
    record_agreement(@target, Document::MOTORPOOL_POLICY_TAG, year: @past_year,
                     signed_at: Time.zone.local(2025, 7, 9, 9, 5, 0), signed_by_id: @admin.id)
    record_agreement(@target, Document::PERSONAL_VEHICLE_AGREEMENT_TAG, year: @past_year)
    sign_in_as(@admin)

    get person_vehicles_path(@target, year: Current.year)

    assert_equal [["Personal Vehicle Agreement", "Not signed", "—", "—"],
                  ["Vehicle Use Protocol", "Signed", "Thu Apr 2, 2026 @ 19:30", "Self"]], agreement_rows

    get person_vehicles_path(@target, year: @past_year)

    assert_equal [["Personal Vehicle Agreement", "Signed", "—", "—"],
                  ["Vehicle Use Protocol", "Signed", "Wed Jul 9, 2025 @ 09:05", @admin.callsign]], agreement_rows
    assert_select "td a[href=?]", person_path(@admin), text: @admin.callsign
  end

  test "admin authorizes and deletes each type with audit logs and specific flashes" do
    sign_in_as(@admin)

    PersonAuthorization::TYPES.each do |type|
      assert_difference -> { ActionLog.where(event: "person-authorization-create", target_person_id: @target.id).count }, 1 do
        patch update_authorization_person_vehicles_path(@target, year: Current.year), params: {
          authorizations: { type => "1" }
        }
      end
      assert_redirected_to person_vehicles_path(@target, year: Current.year)
      assert_equal "Authorization added.", flash[:success]

      row = PersonAuthorization.find_by!(person_id: @target.id, year: Current.year,
                                         authorization_type: type, authorized_thru: PersonAuthorization::MANUAL)
      assert_equal @admin.id, row.authorized_by_id

      assert_difference -> { ActionLog.where(event: "person-authorization-delete", target_person_id: @target.id).count }, 1 do
        patch update_authorization_person_vehicles_path(@target, year: Current.year), params: {
          authorizations: { type => "0" }
        }
      end
      assert_redirected_to person_vehicles_path(@target, year: Current.year)
      assert_equal "Authorization deleted.", flash[:success]
      assert_not PersonAuthorization.exists?(person_id: @target.id, year: Current.year, authorization_type: type)
    end
  end

  test "repeat authorize and repeat delete clicks do not raise or write a second log row" do
    sign_in_as(@admin)

    patch update_authorization_person_vehicles_path(@target, year: Current.year), params: {
      authorizations: { PersonAuthorization::ORG_VEHICLE_INSURANCE => "1" }
    }
    assert_redirected_to person_vehicles_path(@target, year: Current.year)

    assert_no_difference -> { ActionLog.where(target_person_id: @target.id).count } do
      patch update_authorization_person_vehicles_path(@target, year: Current.year), params: {
        authorizations: { PersonAuthorization::ORG_VEHICLE_INSURANCE => "1" }
      }
    end
    assert_redirected_to person_vehicles_path(@target, year: Current.year)
    assert_equal "Authorization added.", flash[:success]

    patch update_authorization_person_vehicles_path(@target, year: Current.year), params: {
      authorizations: { PersonAuthorization::ORG_VEHICLE_INSURANCE => "0" }
    }
    assert_redirected_to person_vehicles_path(@target, year: Current.year)

    assert_no_difference -> { ActionLog.where(target_person_id: @target.id).count } do
      patch update_authorization_person_vehicles_path(@target, year: Current.year), params: {
        authorizations: { PersonAuthorization::ORG_VEHICLE_INSURANCE => "0" }
      }
    end
    assert_redirected_to person_vehicles_path(@target, year: Current.year)
    assert_equal "Authorization deleted.", flash[:success]
  end

  test "unknown type, empty payload, multiple entries, or bad value answers 400 and changes nothing" do
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, thru: PersonAuthorization::MANUAL)
    sign_in_as(@admin)

    [
      { authorizations: { "no-such-type" => "1" } },
      { authorizations: {} },
      { authorizations: { PersonAuthorization::MVR_ELIGIBLE => "1", PersonAuthorization::PERSONAL_VEHICLE => "1" } },
      { authorizations: { PersonAuthorization::MVR_ELIGIBLE => "yes" } },
      {}
    ].each do |payload|
      assert_no_difference -> { ActionLog.where(target_person_id: @target.id).count }, payload.inspect do
        patch update_authorization_person_vehicles_path(@target, year: Current.year), params: payload
      end
      assert_response :bad_request, payload.inspect
    end

    assert PersonAuthorization.exists?(person_id: @target.id, year: Current.year,
                                       authorization_type: PersonAuthorization::MVR_ELIGIBLE)
  end

  test "admin saves muted dashboard steps" do
    sign_in_as(@admin)

    patch update_muted_steps_person_vehicles_path(@target, year: Current.year), params: {
      person_event: { ignore_mvr: "1", ignore_pvr: "1" }
    }

    assert_redirected_to person_vehicles_path(@target, year: Current.year)
    assert_equal "Dashboard steps saved.", flash[:success]
    event = PersonEvent.find_for_person_year(@target.id, Current.year)
    assert event.ignore_mvr
    assert event.ignore_pvr
  end

  test "vehicle manager sees read-only authorizations without edit buttons or forms and sees View Agreements" do
    record_authorization(@target, PersonAuthorization::ORG_VEHICLE_INSURANCE, thru: PersonAuthorization::MANUAL)
    sign_in_as(@vehicle_manager)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    PersonAuthorization::TYPES.each do |type|
      assert_equal [], section_buttons(type)
    end
    assert_select "input[name='person_event[ignore_mvr]']", count: 0
    assert_select "input[name='person[vehicle_blacklisted]']", count: 0
    assert_select "a[href=?]", person_agreements_path(@target, year: Current.year), text: "View Agreements"
  end

  test "viewer without Agreements access sees read-only authorizations without edit controls or View Agreements link" do
    sign_in_as(@viewer)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    PersonAuthorization::TYPES.each do |type|
      assert_equal "Not authorized", section_badge(type)
      assert_equal [], section_buttons(type)
    end
    assert_select "input[name='person_event[ignore_mvr]']", count: 0
    assert_select "input[name='person[vehicle_blacklisted]']", count: 0
    assert_select "a[href=?]", person_agreements_path(@target, year: Current.year), count: 0
  end

  test "non-admins are refused authorization, muted-steps, and blacklist updates" do
    [@vehicle_manager, @viewer].each do |actor|
      sign_in_as(actor)

      assert_no_difference -> { PersonAuthorization.where(person_id: @target.id).count } do
        patch update_authorization_person_vehicles_path(@target, year: Current.year), params: {
          authorizations: { PersonAuthorization::ORG_VEHICLE_INSURANCE => "1" }
        }
      end
      assert_redirected_to person_vehicles_path(@target, year: Current.year)
      assert_equal "Admin permission required to update vehicle records.", flash[:error]

      assert_no_difference -> { PersonEvent.where(person_id: @target.id).count } do
        patch update_muted_steps_person_vehicles_path(@target, year: Current.year), params: {
          person_event: { ignore_mvr: "1" }
        }
      end
      assert_redirected_to person_vehicles_path(@target, year: Current.year)
      assert_equal "Admin permission required to update vehicle records.", flash[:error]

      patch update_blacklist_person_vehicles_path(@target, year: Current.year), params: {
        person: { vehicle_blacklisted: "1" }
      }
      assert_redirected_to person_vehicles_path(@target, year: Current.year)
      assert_equal "Admin permission required to update vehicle records.", flash[:error]
      assert_not @target.reload.vehicle_blacklisted
    end
  end

  test "past-year page is read-only, omits held sign-up positions, uses past-year sentences, and notes pre-2024 limit" do
    held_signup = positions(:mentor_lead)
    held_signup.update_columns(active: true, mvr_signup_eligible: true)
    PersonPosition.create!(person_id: @target.id, position_id: held_signup.id)

    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, year: @past_year,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    record_authorization(@target, PersonAuthorization::ORG_VEHICLE_INSURANCE, year: Current.year,
                         thru: PersonAuthorization::MANUAL)
    sign_in_as(@admin)

    get person_vehicles_path(@target, year: @past_year)

    assert_response :success
    PersonAuthorization::TYPES.each do |type|
      assert_equal [], section_buttons(type)
    end
    assert_select "input[name='person_event[ignore_mvr]']", count: 0
    assert_select "body", text: /Viewing a previous event year\./
    assert_no_match(/first recorded in 2024/, response.body)

    assert_equal "Not authorized", section_badge(PersonAuthorization::ORG_VEHICLE_INSURANCE)
    assert_includes section_for(PersonAuthorization::ORG_VEHICLE_INSURANCE).text, "None"

    mvr = section_for(PersonAuthorization::MVR_ELIGIBLE)
    assert_equal "Authorized", section_badge(PersonAuthorization::MVR_ELIGIBLE)
    assert_includes mvr.text, teams(:khaki_team).title
    assert_not_includes mvr.text, held_signup.title
    assert_includes mvr.text, "No sign-up granted this."

    pvr = section_for(PersonAuthorization::PERSONAL_VEHICLE)
    assert_equal "Not authorized", section_badge(PersonAuthorization::PERSONAL_VEHICLE)
    assert_includes pvr.text, "No team or position granted this."
    assert_includes pvr.text, "No position grants this through a sign-up."

    get person_vehicles_path(@target, year: 2023)

    assert_response :success
    assert_match(/Teams, positions, and sign-ups were first recorded in 2024\./, response.body)
  end

  test "past-year authorization and muted-steps updates are rejected even for admin" do
    sign_in_as(@admin)

    assert_no_difference -> { PersonAuthorization.where(person_id: @target.id).count } do
      patch update_authorization_person_vehicles_path(@target, year: @past_year), params: {
        authorizations: { PersonAuthorization::ORG_VEHICLE_INSURANCE => "1" }
      }
    end
    assert_redirected_to person_vehicles_path(@target, year: @past_year)
    assert_equal "Vehicle authorizations may only be changed for the current year.", flash[:error]

    assert_no_difference -> { PersonEvent.where(person_id: @target.id).count } do
      patch update_muted_steps_person_vehicles_path(@target, year: @past_year), params: {
        person_event: { ignore_mvr: "1" }
      }
    end
    assert_redirected_to person_vehicles_path(@target, year: @past_year)
    assert_equal "Vehicle authorizations may only be changed for the current year.", flash[:error]
  end

  test "old flag and agreement routes are removed" do
    assert_not respond_to?(:update_mvr_flags_person_vehicles_path)
    assert_not respond_to?(:update_pvr_flags_person_vehicles_path)
    assert_not respond_to?(:update_agreements_person_vehicles_path)
    sign_in_as(@admin)

    %w[update_mvr_flags update_pvr_flags update_agreements].each do |action|
      patch "/person/#{@target.id}/vehicles/#{action}", params: { year: Current.year }
      assert_response :not_found
    end
  end

  test "year selector includes years known only from person_agreement or person_authorization and excludes year 0" do
    record_agreement(@target, Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG)
    record_agreement(@target, Document::MOTORPOOL_POLICY_TAG, year: 2023)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, year: 2022)
    sign_in_as(@admin)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    assert_select "select[name='year'] option[value='2023']", minimum: 1
    assert_select "select[name='year'] option[value='2022']", minimum: 1
    assert_select "select[name='year'] option[value='0']", count: 0
  end

  test "year selector offers a past authorization year and omits a future one" do
    past_year = Current.year - 2
    future_year = Current.year + 1
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, year: past_year)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, year: future_year)
    sign_in_as(@admin)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    assert_select "select[name='year'] option[value='#{past_year}']", minimum: 1
    assert_select "select[name='year'] option[value='#{future_year}']", count: 0
  end

  test "admin updates blacklist" do
    sign_in_as(@admin)

    patch update_blacklist_person_vehicles_path(@target, year: Current.year), params: {
      person: { vehicle_blacklisted: "1" }
    }

    assert_redirected_to person_vehicles_path(@target, year: Current.year)
    assert @target.reload.vehicle_blacklisted
  end

  test "blacklisted person sees danger callout" do
    @target.update!(vehicle_blacklisted: true)
    sign_in_as(@admin)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    assert_select "body", text: /Vehicle Blacklisted/
  end

  private

  def section_for(type)
    section = css_select("#authorization-#{type}").first
    assert_not_nil section, "expected section #authorization-#{type}"
    section
  end

  def section_badge(type)
    section_for(type).css(".badge").first&.text&.squish
  end

  def section_buttons(type)
    section_for(type).css("a[data-turbo-method='patch']").map { |a| a.text.squish }
  end

  def agreement_rows
    table = css_select("main table").first
    table.css("tbody tr").map { |row| row.css("th, td").map { |cell| cell.text.squish } }
  end

  def count_queries(&)
    count = 0
    callback = lambda do |*, payload|
      next if payload[:name].in?(%w[SCHEMA TRANSACTION]) || payload[:cached]

      count += 1
    end
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record", &)
    count
  end

  def ensure_role(id, title)
    role = Role.find_or_initialize_by(id: id)
    role.title = title
    role.save!
  end

  def grant_role(person, role_id)
    PersonRole.find_or_create_by!(person_id: person.id, role_id: role_id)
    RoleManager.purge_person(person.id.to_s)
  end
end
# rubocop:enable Metrics/ClassLength
