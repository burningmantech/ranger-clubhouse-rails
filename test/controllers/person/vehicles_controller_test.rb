# frozen_string_literal: true

require "test_helper"

# rubocop:disable Metrics/ClassLength
class Person::VehiclesControllerTest < ActionDispatch::IntegrationTest
  include AgreementTestHelper
  include AuthenticationTestHelper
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
    @target.update!(vehicle_blacklisted: false)
  end

  teardown do
    Current.reset
    travel_back
    Rails.cache.clear
  end

  test "admin current-year page shows flag forms and read-only agreements with link" do
    record_agreement(@target, Document::MOTORPOOL_POLICY_TAG, year: Current.year)
    sign_in_as(@admin)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    assert_select "body", text: /Driving Privileges/i
    assert_select "input[name='person_event[org_vehicle_insurance]'][type='checkbox']", count: 1
    assert_select "input[name='person_event[may_request_stickers]'][type='checkbox']", count: 1
    assert_select "input[type='submit'][value='Save MVR Flags']", count: 1
    assert_select "input[type='submit'][value='Save PVR Flags']", count: 1
    assert_select "input[type='submit'][value='Save Agreements']", count: 0
    assert_select "input[name='person[vehicle_blacklisted]'][type='checkbox']", count: 1
    assert_select "input[type='submit'][value='Save Blacklist']", count: 1
    assert_select "body", text: /Before You Save/, count: 0
    assert_select "main", text: /#{Current.year} Vehicle Agreements/
    assert_equal [["Personal Vehicle Agreement", "Not signed", "—", "—"],
                  ["Vehicle Use Protocol", "Signed", "—", "—"]], agreement_rows
    assert_select "a[href=?]", person_agreements_path(@target, year: Current.year), text: "View Agreements"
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

  # Clubhouse 2 offered these flags to Admin alone; Vehicle Management
  # (with Event Management here) only reads them, and sees the Agreements link.
  test "vehicle manager sees no edit forms and sees the View Agreements link" do
    sign_in_as(@vehicle_manager)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    assert_select "input[name='person_event[org_vehicle_insurance]'][type='checkbox']", count: 0
    assert_select "input[name='person_event[may_request_stickers]'][type='checkbox']", count: 0
    assert_select "input[name='person[vehicle_blacklisted]'][type='checkbox']", count: 0
    assert_select "a[href=?]", person_agreements_path(@target, year: Current.year), text: "View Agreements"
  end

  test "vehicle manager is refused every flag update and changes nothing" do
    sign_in_as(@vehicle_manager)

    {
      update_mvr_flags_person_vehicles_path(@target, year: Current.year) => { org_vehicle_insurance: "1" },
      update_pvr_flags_person_vehicles_path(@target, year: Current.year) => { may_request_stickers: "1" }
    }.each do |path, fields|
      assert_no_difference -> { PersonEvent.where(person_id: @target.id).count }, path do
        patch path, params: { person_event: fields }
      end
      assert_redirected_to person_vehicles_path(@target, year: Current.year)
      assert_equal "Admin permission required to update vehicle records.", flash[:error]
    end
  end

  test "non-editor viewer without Agreements access sees the agreements table without the link" do
    sign_in_as(@viewer)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    assert_select "input[name='person_event[org_vehicle_insurance]'][type='checkbox']", count: 0
    assert_select "input[name='person_event[may_request_stickers]'][type='checkbox']", count: 0
    assert_select "input[name='person[vehicle_blacklisted]'][type='checkbox']", count: 0
    assert_select "body", text: /not authorized/
    assert_select "a[href=?]", person_agreements_path(@target, year: Current.year), count: 0
  end

  test "update_agreements route is removed" do
    assert_not respond_to?(:update_agreements_person_vehicles_path)
    sign_in_as(@admin)

    patch "/person/#{@target.id}/vehicles/update_agreements", params: { year: Current.year }

    assert_response :not_found
  end

  test "year selector includes years known only from person_agreement and excludes lifetime year 0" do
    record_agreement(@target, Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG)
    record_agreement(@target, Document::MOTORPOOL_POLICY_TAG, year: 2023)
    sign_in_as(@admin)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    assert_select "select[name='year'] option[value='2023']", minimum: 1
    assert_select "select[name='year'] option[value='0']", count: 0
  end

  test "past-year page hides edit forms even for admin" do
    sign_in_as(@admin)

    get person_vehicles_path(@target, year: @past_year)

    assert_response :success
    assert_select "input[name='person_event[org_vehicle_insurance]'][type='checkbox']", count: 0
  end

  test "admin updates MVR flags" do
    sign_in_as(@admin)

    patch update_mvr_flags_person_vehicles_path(@target, year: Current.year), params: {
      person_event: {
        org_vehicle_insurance: "1",
        mvr_eligible: "1",
        ignore_mvr: "0"
      }
    }

    assert_redirected_to person_vehicles_path(@target, year: Current.year)
    event = PersonEvent.find_for_person_year(@target.id, Current.year)
    assert event.org_vehicle_insurance
    assert event.mvr_eligible
    assert_not event.ignore_mvr
  end

  test "admin updates PVR flags" do
    sign_in_as(@admin)

    patch update_pvr_flags_person_vehicles_path(@target, year: Current.year), params: {
      person_event: {
        may_request_stickers: "1",
        ignore_pvr: "1"
      }
    }

    assert_redirected_to person_vehicles_path(@target, year: Current.year)
    event = PersonEvent.find_for_person_year(@target.id, Current.year)
    assert event.may_request_stickers
    assert event.ignore_pvr
  end

  test "admin updates blacklist" do
    sign_in_as(@admin)

    patch update_blacklist_person_vehicles_path(@target, year: Current.year), params: {
      person: { vehicle_blacklisted: "1" }
    }

    assert_redirected_to person_vehicles_path(@target, year: Current.year)
    assert @target.reload.vehicle_blacklisted
  end

  test "vehicle manager cannot update blacklist" do
    sign_in_as(@vehicle_manager)

    patch update_blacklist_person_vehicles_path(@target, year: Current.year), params: {
      person: { vehicle_blacklisted: "1" }
    }

    assert_redirected_to person_vehicles_path(@target, year: Current.year)
    assert_equal "Admin permission required to update vehicle records.", flash[:error]
    assert_not @target.reload.vehicle_blacklisted
  end

  test "non-editor viewer cannot update MVR flags" do
    sign_in_as(@viewer)

    patch update_mvr_flags_person_vehicles_path(@target, year: Current.year), params: {
      person_event: { org_vehicle_insurance: "1" }
    }

    assert_redirected_to person_vehicles_path(@target, year: Current.year)
    assert_equal "Admin permission required to update vehicle records.", flash[:error]
    event = PersonEvent.find_for_person_year(@target.id, Current.year)
    assert_not event&.org_vehicle_insurance
  end

  test "past-year flag update is rejected" do
    sign_in_as(@admin)

    patch update_mvr_flags_person_vehicles_path(@target, year: @past_year), params: {
      person_event: { org_vehicle_insurance: "1" }
    }

    assert_redirected_to person_vehicles_path(@target, year: @past_year)
    assert_equal "Vehicle authorizations may only be changed for the current year.", flash[:error]
    event = PersonEvent.find_for_person_year(@target.id, @past_year)
    assert_not event&.org_vehicle_insurance
  end

  test "blacklisted person sees danger callout" do
    @target.update!(vehicle_blacklisted: true)
    sign_in_as(@admin)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    assert_select "body", text: /Vehicle Blacklisted/
  end

  private

  # Title, status, date and signer of each agreement row, top to bottom.
  def agreement_rows
    css_select("main tbody tr").map { |row| row.css("th, td").map { |cell| cell.text.squish } }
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
