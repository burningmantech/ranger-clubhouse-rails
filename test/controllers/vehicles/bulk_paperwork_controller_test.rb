# frozen_string_literal: true

require "test_helper"

class Vehicles::BulkPaperworkControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TimesheetAdminTestHelper # ensure_role / grant_role
  include DomIdTestHelper

  setup do
    Rails.cache.clear
    Current.reset

    @admin = person(:active_ranger)
    @vehicle_manager = person(:retired_ranger)
    @outsider = person(:inactive_ranger)
    @target = person(:auditor_ranger)

    ensure_role(Role::ADMIN, "Admin")
    ensure_role(Role::VEHICLE_MANAGEMENT, "Vehicle Management")
    grant_role(@admin, Role::ADMIN)
    grant_role(@vehicle_manager, Role::VEHICLE_MANAGEMENT)

    sign_in_as(@admin)
  end

  teardown do
    Current.reset
    Rails.cache.clear
  end

  def preview_params(records, action: "signed_motorpool_agreement", reason: nil)
    { bulk_action: action, records:, reason: }.compact
  end

  # ---------------------------------------------------------------- access

  test "an admin reaches the form" do
    get vehicles_bulk_paperwork_path

    assert_response :success
    assert_select "h1", /Bulk Record Vehicle Paperwork/
    assert_unique_dom_ids
  end

  test "a vehicle manager reaches the form" do
    sign_in_as(@vehicle_manager)

    get vehicles_bulk_paperwork_path

    assert_response :success
  end

  test "someone with neither role is turned away" do
    sign_in_as(@outsider)

    get vehicles_bulk_paperwork_path

    assert_redirected_to me_root_path
    assert_match(/vehicle management/i, flash[:error])
  end

  test "all four paperwork flags are offered" do
    get vehicles_bulk_paperwork_path

    %w[signed_motorpool_agreement org_vehicle_insurance mvr_eligible may_request_stickers].each do |id|
      assert_select "select[name=bulk_action] option[value=?]", id
    end
  end

  test "the read-only audit is linked from the form" do
    get vehicles_bulk_paperwork_path

    assert_select "a[href=?]", vehicles_paperwork_path
  end

  # --------------------------------------------------------------- preview

  test "preview writes nothing" do
    assert_no_difference ["PersonAuthorization.count", "PersonAgreement.count"] do
      post vehicles_preview_bulk_paperwork_path, params: preview_params(@target.callsign)
      post vehicles_preview_bulk_paperwork_path, params: preview_params(@target.callsign, action: "mvr_eligible")
    end

    assert_response :unprocessable_entity
    assert_select "tbody tr", 1
    assert_unique_dom_ids
  end

  # ----------------------------------------------------------------- apply

  test "apply records each authorization as a manual row for the current year" do
    {
      "org_vehicle_insurance" => PersonAuthorization::ORG_VEHICLE_INSURANCE,
      "mvr_eligible" => PersonAuthorization::MVR_ELIGIBLE,
      "may_request_stickers" => PersonAuthorization::PERSONAL_VEHICLE
    }.each do |action_id, type|
      post vehicles_bulk_paperwork_path, params: preview_params(@target.callsign, action: action_id, reason: "batch")

      assert_response :unprocessable_entity
      row = PersonAuthorization.find_by(
        person_id: @target.id, year: Current.year,
        authorization_type: type, authorized_thru: PersonAuthorization::MANUAL,
        entity_id: PersonAuthorization::NO_ENTITY
      )
      assert_not_nil row, "#{action_id} should record a manual #{type} authorization"
      assert_equal @admin.id, row.authorized_by_id
    end
  end

  test "apply records motorpool agreement in person_agreement with an agreement-signature log" do
    assert_difference -> { ActionLog.where(target_person_id: @target.id, event: "agreement-signature").count }, 1 do
      post vehicles_bulk_paperwork_path, params: preview_params(@target.callsign)
    end

    assert_response :unprocessable_entity
    assert Agreements.did_sign_document?(@target, Document::MOTORPOOL_POLICY_TAG, year: Current.year)
    log = ActionLog.where(target_person_id: @target.id, event: "agreement-signature").order(:id).last
    assert_equal({ "tag" => Document::MOTORPOOL_POLICY_TAG, "signature" => true }, log.data)
    assert_equal @admin.id, log.person_id
  end

  test "apply still records a manual authorization for someone already eligible through a team" do
    PersonAuthorization.create!(
      person: @target, year: Current.year,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::THRU_TEAM, entity_id: 99
    )

    post vehicles_bulk_paperwork_path, params: preview_params(@target.callsign, action: "mvr_eligible")

    assert PersonAuthorization.exists?(
      person_id: @target.id, year: Current.year,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::MANUAL
    )
  end

  test "a motorpool signature already recorded reads as no change, writes no log, and keeps the banner amber" do
    PersonAgreement.create!(person: @target, agreement_tag: Document::MOTORPOOL_POLICY_TAG, year: Current.year)

    assert_no_difference -> { ActionLog.where(event: "agreement-signature").count } do
      post vehicles_bulk_paperwork_path, params: preview_params(@target.callsign)
    end

    assert_select "body", /Nothing was changed/
  end

  test "one year's paperwork does not touch another year's row" do
    PersonEvent.create!(person_id: @target.id, year: Current.year - 1)

    post vehicles_bulk_paperwork_path, params: preview_params(@target.callsign)

    assert_not Agreements.did_sign_document?(@target, Document::MOTORPOOL_POLICY_TAG, year: Current.year - 1)
    assert Agreements.did_sign_document?(@target, Document::MOTORPOOL_POLICY_TAG, year: Current.year)
  end

  # ------------------------------------------------------------------ edit

  test "going back to edit keeps the list and the chosen action" do
    post vehicles_edit_bulk_paperwork_path,
         params: preview_params(@target.callsign, action: "mvr_eligible", reason: "MVR batch")

    assert_response :unprocessable_entity
    assert_select "textarea[name=records]", text: @target.callsign
    assert_select "select[name=bulk_action] option[selected][value=mvr_eligible]"
    assert_select "input[name=reason][value=?]", "MVR batch"
  end

  # ------------------------------------------------------------------ audit

  # person_event keeps no history of its own, so this row is the whole trail --
  # which is why it names every line, not only the ones that wrote.
  test "the commit log names the lines that could not be used, not just the successes" do
    post vehicles_bulk_paperwork_path,
         params: preview_params("#{@target.callsign}\nnosuchcallsign", reason: "signed at the gate")

    log = ActionLog.where(event: "bulk-upload").last
    results = log.data["results"]

    assert_equal 2, results.size, "every line is reported, not just the ones that wrote"
    assert_equal "success", results.find { |r| r["callsign"] == @target.callsign }["status"]

    refused = results.find { |r| r["callsign"] == "nosuchcallsign" }
    assert_equal "not_found", refused["status"]
    assert_match(/not found/i, refused["details"])
    assert_equal "signed at the gate", log.data["reason"]
  end

  # The banner is amber, not green, when nothing was written: a run where every
  # line was unusable wrote nothing, and green invites a reader scanning by
  # colour to move on from a job that did not happen.
  test "a run that changed nothing does not paint the banner green" do
    post vehicles_bulk_paperwork_path, params: preview_params("nosuchcallsign")

    assert_select "body", /Nothing was changed/
    assert_select ".alert-success", 0
  end
end
