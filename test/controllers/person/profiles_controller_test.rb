# frozen_string_literal: true

require "test_helper"

class Person::ProfilesControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TimesheetAdminTestHelper

  setup do
    Rails.cache.clear

    @target = person(:active_ranger)
    @admin = person(:auditor_ranger)
    @vc = person(:echelon_ranger)
    @em = person(:ranger_with_custom_gender)
    @view_pii_user = person(:retired_ranger)
    @no_one = person(:inactive_ranger)

    ensure_role(Role::ADMIN, "Admin")
    ensure_role(Role::VC_INTERFACE, "Volunteer Coordinator")
    ensure_role(Role::EVENT_MANAGEMENT, "Event Management")
    ensure_role(Role::VIEW_PII, "View PII")

    grant_role(@admin, Role::ADMIN)
    grant_role(@vc, Role::VC_INTERFACE)
    grant_role(@em, Role::EVENT_MANAGEMENT)
    grant_role(@view_pii_user, Role::VIEW_PII)

    @target.update!(
      street1: "100 Test Lane",
      city: "Black Rock City",
      state: "Nevada",
      zip: "89412",
      country: "United States",
      home_phone: "+17755550102",
      email: "target@example.com",
      camp_location: "Camp Test, 6:00 & B",
      emergency_contact: "Jane Doe, sister, 555-9999",
      tshirt_swag_id: nil,
      long_sleeve_swag_id: nil
    )
  end

  teardown do
    Rails.cache.clear
  end

  # ----- Access gating -----

  test "admin can view another person's profile" do
    sign_in_as(@admin)
    get person_profile_path(@target)
    assert_response :success
    assert_match @target.callsign, response.body
  end

  test "vc can view another person's profile" do
    sign_in_as(@vc)
    get person_profile_path(@target)
    assert_response :success
  end

  test "event_management can view another person's profile" do
    sign_in_as(@em)
    get person_profile_path(@target)
    assert_response :success
  end

  test "view_pii alone can view another person's profile" do
    sign_in_as(@view_pii_user)
    get person_profile_path(@target)
    assert_response :success
  end

  test "user with no qualifying role is redirected" do
    sign_in_as(@no_one)
    get person_profile_path(@target)
    assert_redirected_to me_root_path
  end

  # ----- Section visibility -----

  test "admin sees mailing address" do
    sign_in_as(@admin)
    get person_profile_path(@target)
    assert_match "100 Test Lane", response.body
  end

  test "vc sees mailing address" do
    sign_in_as(@vc)
    get person_profile_path(@target)
    assert_match "100 Test Lane", response.body
  end

  test "view_pii sees mailing address" do
    sign_in_as(@view_pii_user)
    get person_profile_path(@target)
    assert_match "100 Test Lane", response.body
  end

  test "event_management does NOT see mailing address" do
    sign_in_as(@em)
    get person_profile_path(@target)
    assert_no_match "100 Test Lane", response.body
  end

  test "admin sees email and phone in identity card" do
    sign_in_as(@admin)
    get person_profile_path(@target)
    assert_match "target@example.com", response.body
  end

  test "event_management does NOT see email/phone in identity card" do
    sign_in_as(@em)
    get person_profile_path(@target)
    assert_no_match "target@example.com", response.body
  end

  test "view_pii does NOT see identity basics card" do
    sign_in_as(@view_pii_user)
    get person_profile_path(@target)
    assert_no_match "Legal name", response.body
  end

  test "admin sees emergency contact" do
    sign_in_as(@admin)
    get person_profile_path(@target)
    assert_match "Jane Doe", response.body
  end

  test "event_management sees emergency contact (event_management grants can_view_emergency_contact) while Event Management On Playa enabled" do
    Setting.find_or_create_by(name: Setting::EVENT_MANAGEMENT_ON_PLAYA_ENABLED).update!(value: "true")
    sign_in_as(@em)
    get person_profile_path(@target)
    assert_match "Jane Doe", response.body
  end

  test "event_management cannot see emergency contact (event_management grants can_view_emergency_contact) while Event Management On Playa disabled" do
    Setting.find_or_create_by(name: Setting::EVENT_MANAGEMENT_ON_PLAYA_ENABLED).update!(value: "false")
    sign_in_as(@em)
    get person_profile_path(@target)
    assert_no_match "Jane Doe", response.body
  end

  test "view_pii sees emergency contact denial message" do
    sign_in_as(@view_pii_user)
    get person_profile_path(@target)
    assert_match "not permitted to view the emergency contact", response.body
  end

  test "admin sees Alert Preferences section" do
    sign_in_as(@admin)
    get person_profile_path(@target)
    assert_match "Alert Preferences", response.body
  end

  test "vc does NOT see Alert Preferences section" do
    sign_in_as(@vc)
    get person_profile_path(@target)
    assert_no_match "Alert Preferences", response.body
  end

  test "event_management does NOT see Alert Preferences section" do
    sign_in_as(@em)
    get person_profile_path(@target)
    assert_no_match "Alert Preferences", response.body
  end

  test "non-admin does NOT see My Information Is Correct button" do
    sign_in_as(@vc)
    get person_profile_path(@target)
    assert_no_match "My Information Is Correct", response.body
  end

  # ----- Edit gating -----

  test "admin can GET edit for any section" do
    sign_in_as(@admin)
    get person_edit_profile_section_path(@target, "identity-info")
    assert_response :success
  end

  test "vc can GET edit for any section" do
    sign_in_as(@vc)
    get person_edit_profile_section_path(@target, "mailing-address")
    assert_response :success
  end

  test "event_management cannot GET edit (read-only)" do
    sign_in_as(@em)
    get person_edit_profile_section_path(@target, "identity-info")
    assert_redirected_to person_profile_path(@target)
  end

  test "view_pii cannot GET edit (read-only)" do
    sign_in_as(@view_pii_user)
    get person_edit_profile_section_path(@target, "mailing-address")
    assert_redirected_to person_profile_path(@target)
  end

  test "admin can update a section" do
    sign_in_as(@admin)
    patch person_profile_section_path(@target, "camp"),
          params: { person: { camp_location: "Updated by admin" } }
    assert_redirected_to person_profile_path(@target)
    @target.reload
    assert_equal "Updated by admin", @target.camp_location
  end

  test "vc can update a section" do
    sign_in_as(@vc)
    patch person_profile_section_path(@target, "emergency-contact"),
          params: { person: { emergency_contact: "Updated EC by VC" } }
    assert_redirected_to person_profile_path(@target)
    @target.reload
  assert_equal "Updated EC by VC", @target.emergency_contact
  end

  # A password link goes to the email on file, so this is how an account is taken.
  test "vc can change a Ranger's email but not an Admin's" do
    sign_in_as(@vc)

    patch person_profile_section_path(@target, "identity-info"), params: { person: { email: "moved@example.com" } }
    assert_equal "moved@example.com", @target.reload.email

    patch person_profile_section_path(@admin, "identity-info"), params: { person: { email: "taken@example.com" } }
    assert_redirected_to person_profile_path(@admin)
    assert_equal "Only an Admin can change the email address of an Admin or Tech Ninja.", flash[:error]
    assert_not_equal "taken@example.com", @admin.reload.email
  end

  # Owner's ruling, 2026-12-31: a VC may change the sign-in email only of an
  # account holding no permission; an Admin, except a Tech Ninja's, which
  # takes a Tech Ninja.
  test "a VC cannot change the email of an account holding a permission, and a Tech Ninja's takes a Tech Ninja" do
    sign_in_as(@vc)
    patch person_profile_section_path(@view_pii_user, "identity-info"), params: { person: { email: "pii@example.com" } }
    assert_equal "Only an Admin can change the email address of an account that holds a permission.", flash[:error]
    assert_not_equal "pii@example.com", @view_pii_user.reload.email

    ensure_role(Role::TECH_NINJA, "Tech Ninja")
    grant_role(@view_pii_user, Role::TECH_NINJA)
    sign_in_as(@admin)
    patch person_profile_section_path(@view_pii_user, "identity-info"), params: { person: { email: "pii@example.com" } }
    assert_equal "Only a Tech Ninja can change the email address of a Tech Ninja.", flash[:error]
    assert_not_equal "pii@example.com", @view_pii_user.reload.email

    patch person_profile_section_path(@em, "identity-info"), params: { person: { email: "em@example.com" } }
    assert_equal "em@example.com", @em.reload.email
  end

  # A permission that is dormant today (its position needs its holder signed
  # in) is still one: whoever holds the email can wake it.
  test "a VC cannot change the email of an account whose only permission is dormant" do
    ensure_role(Role::VIEW_EMAIL, "View Email")
    position = Position.create!(title: "Sign-In Position", type: Position::TYPE_FRONTLINE, active: true,
                                require_signin_for_roles: true)
    PositionRole.create!(position_id: position.id, role_id: Role::VIEW_EMAIL)
    PersonPosition.create!(person_id: @target.id, position_id: position.id)
    sign_in_as(@vc)

    patch person_profile_section_path(@target, "identity-info"), params: { person: { email: "moved@example.com" } }

    assert_equal "Only an Admin can change the email address of an account that holds a permission.", flash[:error]
    assert_equal "target@example.com", @target.reload.email
  end

  # The form sends back a stored "Name@Example.com", which the normalizer
  # lowercases: the same address, not a change a VC is refused.
  test "a VC saves a phone change for a permission holder whose stored email is in mixed case" do
    # String form: update_column would run the normalizer.
    Person.where(id: @view_pii_user.id).update_all("email = 'Mixed.Case@Example.com'")
    sign_in_as(@vc)

    patch person_profile_section_path(@view_pii_user, "identity-info"),
          params: { person: { email: "Mixed.Case@Example.com", home_phone: "775 555 0105" } }

    assert_redirected_to person_profile_path(@view_pii_user)
    assert_nil flash[:error]
    assert_equal "+17755550105", @view_pii_user.reload.home_phone
  end

  test "a section's save takes only that section's fields" do
    sign_in_as(@vc)

    patch person_profile_section_path(@target, "camp"),
          params: { person: { camp_location: "Camp Moved", email: "moved@example.com" } }

    assert_equal "Camp Moved", @target.reload.camp_location
    assert_equal "target@example.com", @target.email
  end

  test "vc can turn voucher sharing off and on for another person" do
    sign_in_as(@vc)

    { "1" => "not allowed", "0" => "allowed" }.each do |value, answer|
      patch person_profile_section_path(@target, "identity-info"), params: { person: { prevent_voucher_sharing: value } }

      assert_redirected_to person_profile_path(@target)
      assert_equal value == "1", @target.reload.prevent_voucher_sharing
      follow_redirect!
      assert_select "div", text: /\A\s*Voucher Sharing:\s+#{answer}\s*\z/
    end
  end

  test "staff see and set voucher sharing whatever the person's status" do
    sign_in_as(@vc)
    @target.update_columns(status: Person::PROSPECTIVE)

    get person_profile_path(@target)
    assert_select "span", text: "Voucher Sharing:"
    get person_edit_profile_section_path(@target, "identity-info")
    assert_select "input[type=checkbox][name='person[prevent_voucher_sharing]']"
  end

  test "the voucher link stays off Person > Profile once switched on" do
    sign_in_as(@vc)

    stub_const(ProfilePolicyConcern, :SHOW_VOUCHER_LINK, true) do
      get person_profile_path(@target)
      assert_response :success
      assert_no_match(/Voucher Link/, response.body)
    end
  end

  test "viewers without edit rights cannot change voucher sharing" do
    [@em, @view_pii_user, @no_one].each do |viewer|
      sign_in_as(viewer)
      patch person_profile_section_path(@target, "identity-info"), params: { person: { prevent_voucher_sharing: "1" } }

      assert_response :redirect
      assert_not @target.reload.prevent_voucher_sharing, viewer.callsign
    end
  end

  test "event_management cannot update a section" do
    sign_in_as(@em)
    original = @target.camp_location
    patch person_profile_section_path(@target, "camp"),
          params: { person: { camp_location: "Should not save" } }
    assert_redirected_to person_profile_path(@target)
    @target.reload
    assert_equal original, @target.camp_location
  end

  test "admin update writes ActionLog entry" do
    sign_in_as(@admin)
    assert_difference -> { ActionLog.where(event: "person-profile-update").count }, 1 do
      patch person_profile_section_path(@target, "camp"),
            params: { person: { camp_location: "ActionLog test camp" } }
    end
    log = ActionLog.where(event: "person-profile-update").order(:id).last
    assert_equal @admin.id, log.person_id
    assert_match @target.callsign, log.message
  end

  # ----- mark_reviewed not available on admin route -----

  test "mark_reviewed route is not exposed on admin profile" do
    assert_raises NoMethodError do
      mark_reviewed_person_profile_path(@target)
    end
  end
end
