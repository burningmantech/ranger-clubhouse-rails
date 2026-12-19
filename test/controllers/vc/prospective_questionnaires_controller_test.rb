# frozen_string_literal: true

require "test_helper"

class Vc::ProspectiveQuestionnairesControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TimesheetAdminTestHelper

  setup do
    Rails.cache.clear
    Current.reset

    @admin = person(:active_ranger)
    @vc = person(:echelon_ranger)
    @intake = person(:retired_ranger)
    @handle_editor = person(:ranger_with_custom_gender)
    @sf_importer = person(:auditor_ranger)
    @outsider = person(:inactive_ranger)

    ensure_role(Role::ADMIN, "Admin")
    ensure_role(Role::VC_INTERFACE, "VC")
    ensure_role(Role::INTAKE, "Intake")
    ensure_role(Role::EDIT_HANDLE_RESERVATIONS, "Edit Handle Reservations")
    ensure_role(Role::SALESFORCE_IMPORT, "Salesforce Import")

    grant_role(@admin, Role::ADMIN)
    grant_role(@vc, Role::VC_INTERFACE)
    grant_role(@intake, Role::INTAKE)
    grant_role(@handle_editor, Role::EDIT_HANDLE_RESERVATIONS)
    grant_role(@sf_importer, Role::SALESFORCE_IMPORT)

    @active = prospective_questionnaire(:active_default)
    @draft = prospective_questionnaire(:inactive_draft)

    sign_in_as(@vc)
  end

  teardown do
    Current.reset
    Rails.cache.clear
  end

  # -- Authorization ----------------------------------------------------------

  test "unauthenticated visitor is redirected to sign-in" do
    sign_out

    get vc_prospective_questionnaires_path

    assert_redirected_to root_path
  end

  test "refuses access to people without Admin or VC Interface role" do
    [@outsider, @intake, @handle_editor, @sf_importer].each do |person|
      sign_in_as(person)

      get vc_prospective_questionnaires_path

      assert_redirected_to me_root_path, "#{person.callsign} should be refused"
      assert_equal "Admin or Volunteer Coordinator role required to manage application questionnaires.", flash[:error]
    end
  end

  test "admits Admin role alone and VC Interface role alone" do
    [@admin, @vc].each do |person|
      sign_in_as(person)

      get vc_prospective_questionnaires_path
      assert_response :success
      assert_match @active.title, response.body

      get new_vc_prospective_questionnaire_path
      assert_response :success
    end
  end

  # -- Index ------------------------------------------------------------------

  test "index lists versions with status, application count, and last edited" do
    ProspectiveApplication.create!(
      email: "counter@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_PENDING,
      prospective_questionnaire: @active
    )

    get vc_prospective_questionnaires_path

    assert_response :success
    assert_select "h1", text: "Application Questionnaires"
    assert_select "a[href=?]", new_vc_prospective_questionnaire_path, text: /Add Version/

    assert_select "#prospective-questionnaire-#{@active.id}" do
      assert_match @active.title, response.body
      assert_select ".badge", text: /Active/
      assert_select ".badge", text: /Locked/
      assert_select "a[href=?]", copy_vc_prospective_questionnaire_path(@active), text: /Copy to New Version/
      assert_select "a[href=?][data-turbo-method=delete]", vc_prospective_questionnaire_path(@active), count: 0
    end

    assert_select "#prospective-questionnaire-#{@draft.id}" do
      assert_select ".badge", text: /Inactive/
      assert_select "a[href=?]", edit_vc_prospective_questionnaire_path(@draft), text: /Edit/
      assert_select "a[href=?]", activate_vc_prospective_questionnaire_path(@draft), text: /Activate Version/
      assert_select "a[href=?][data-turbo-method=delete]", vc_prospective_questionnaire_path(@draft),
                    text: /Delete Version/
    end
  end

  # -- New & Create -----------------------------------------------------------

  test "new pre-fills wording from the active version" do
    get new_vc_prospective_questionnaire_path

    assert_response :success
    assert_select "textarea[name=?]", "prospective_questionnaire[why_volunteer_prompt]",
                  text: @active.why_volunteer_prompt
    assert_select "textarea[name=?]", "prospective_questionnaire[known_applicants_prompt]",
                  text: @active.known_applicants_prompt
  end

  test "create saves a new inactive version with creator and updater recorded" do
    assert_difference "ProspectiveQuestionnaire.count", 1 do
      post vc_prospective_questionnaires_path, params: { prospective_questionnaire: valid_params(title: "2028 Intake") }
    end

    created = ProspectiveQuestionnaire.order(:id).last
    assert_redirected_to vc_prospective_questionnaires_path
    assert_equal "Version saved.", flash[:success]
    assert_equal "2028 Intake", created.title
    assert_not created.active?
    assert_equal @vc, created.created_by_person
    assert_equal @vc, created.updated_by_person
    assert_equal 1, ProspectiveQuestionnaire.active.count
  end

  test "create re-renders with 422 when title or a prompt is blank" do
    assert_no_difference "ProspectiveQuestionnaire.count" do
      post vc_prospective_questionnaires_path,
           params: { prospective_questionnaire: valid_params(title: "", why_volunteer_prompt: "") }
    end

    assert_response :unprocessable_entity
    assert_match "Title can&#39;t be blank.", response.body
    assert_match "Why Become a Ranger prompt can&#39;t be blank.", response.body
  end

  # -- Edit & Update ----------------------------------------------------------

  test "updates an unlocked version" do
    patch vc_prospective_questionnaire_path(@draft),
          params: { prospective_questionnaire: valid_params(title: "Updated Draft", why_volunteer_prompt: "Updated why?") }

    assert_redirected_to vc_prospective_questionnaires_path
    assert_equal "Version saved.", flash[:success]
    assert_equal "Updated Draft", @draft.reload.title
    assert_equal "Updated why?", @draft.why_volunteer_prompt
    assert_equal @vc, @draft.updated_by_person
  end

  test "a version with applications is locked on edit and refuses PATCH and DELETE" do
    ProspectiveApplication.create!(
      email: "locked.applicant@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_PENDING,
      prospective_questionnaire: @draft
    )

    get edit_vc_prospective_questionnaire_path(@draft)

    assert_response :success
    assert_match "Version Locked", response.body
    assert_select "a[href=?]", copy_vc_prospective_questionnaire_path(@draft), text: /Copy to New Version/
    assert_select "input[type=submit]", count: 0
    assert_select "a[href=?][data-turbo-method=delete]", vc_prospective_questionnaire_path(@draft), count: 0

    patch vc_prospective_questionnaire_path(@draft),
          params: { prospective_questionnaire: valid_params(title: "Tampered Title") }

    assert_redirected_to edit_vc_prospective_questionnaire_path(@draft)
    assert_match "locked", flash[:error]
    assert_equal "2027 Draft Wording", @draft.reload.title

    assert_no_difference "ProspectiveQuestionnaire.count" do
      delete vc_prospective_questionnaire_path(@draft)
    end

    assert_redirected_to vc_prospective_questionnaires_path
    assert_match "cannot be deleted", flash[:error]
    assert ProspectiveQuestionnaire.exists?(@draft.id)
  end

  # -- Copy -------------------------------------------------------------------

  test "copy creates an editable inactive version from a locked version" do
    ProspectiveApplication.create!(
      email: "copied.applicant@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_PENDING,
      prospective_questionnaire: @draft
    )

    assert_difference "ProspectiveQuestionnaire.count", 1 do
      post copy_vc_prospective_questionnaire_path(@draft)
    end

    copy = ProspectiveQuestionnaire.order(:id).last
    assert_response :see_other
    assert_redirected_to edit_vc_prospective_questionnaire_path(copy)
    assert_equal "Version copied. It stays inactive until you activate it.", flash[:success]
    assert_not copy.active?
    assert_not copy.locked?
    assert_equal @draft.normalized_content, copy.normalized_content

    follow_redirect!
    assert_response :success
    assert_select "input[type=submit][value='Save Version']"
  end

  # -- Activate ---------------------------------------------------------------

  test "activate switches active version in one transaction leaving exactly one active" do
    post activate_vc_prospective_questionnaire_path(@draft)

    assert_response :see_other
    assert_redirected_to vc_prospective_questionnaires_path
    assert_equal "Version activated.", flash[:success]
    assert_predicate @draft.reload, :active?
    assert_not @active.reload.active?
    assert_equal 1, ProspectiveQuestionnaire.active.count
  end

  # -- Delete -----------------------------------------------------------------

  test "deletes an inactive unlocked version" do
    assert_difference "ProspectiveQuestionnaire.count", -1 do
      delete vc_prospective_questionnaire_path(@draft)
    end

    assert_response :see_other
    assert_redirected_to vc_prospective_questionnaires_path
    assert_equal "Version deleted.", flash[:success]
    assert_not ProspectiveQuestionnaire.exists?(@draft.id)
  end

  test "refuses to delete the active version" do
    assert_no_difference "ProspectiveQuestionnaire.count" do
      delete vc_prospective_questionnaire_path(@active)
    end

    assert_response :see_other
    assert_redirected_to vc_prospective_questionnaires_path
    assert_match "active version cannot be deleted", flash[:error]
    assert ProspectiveQuestionnaire.exists?(@active.id)
  end

  # -- HTML Escaping ----------------------------------------------------------

  test "HTML typed into title and prompts is shown as escaped plain text" do
    xss_title = "<script>alert('title')</script>"
    xss_prompt = "<b>Why</b> <script>alert('prompt')</script> {{year}}?"
    xss_help = "<img src=x onerror=alert(1)> help"

    post vc_prospective_questionnaires_path,
         params: {
           prospective_questionnaire: valid_params(
             title: xss_title,
             why_volunteer_prompt: xss_prompt,
             why_volunteer_help_text: xss_help
           )
         }

    created = ProspectiveQuestionnaire.order(:id).last
    ProspectiveApplication.create!(
      email: "xss.check@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_PENDING,
      prospective_questionnaire: created
    )

    get vc_prospective_questionnaires_path
    assert_response :success
    assert_no_match(/<script>alert\('title'\)<\/script>/, response.body)
    assert_includes response.body, "&lt;script&gt;alert(&#39;title&#39;)&lt;/script&gt;"

    get edit_vc_prospective_questionnaire_path(created)
    assert_response :success
    assert_no_match(/<script>alert\('prompt'\)<\/script>/, response.body)
    assert_no_match(/<img src=x onerror=alert\(1\)>/, response.body)
    assert_includes response.body, "&lt;b&gt;Why&lt;/b&gt; &lt;script&gt;alert(&#39;prompt&#39;)&lt;/script&gt;"
    assert_includes response.body, "&lt;img src=x onerror=alert(1)&gt; help"
  end

  private

  def valid_params(overrides = {})
    {
      title: "Test Version",
      why_volunteer_prompt: "Why do you wish to become a Ranger?",
      why_volunteer_help_text: "Write two sentences.",
      handles_prompt: "Provide five callsigns.",
      handles_help_text: "At least four characters each.",
      known_rangers_prompt: "Which Rangers do you know?",
      known_rangers_help_text: "Optional.",
      known_applicants_prompt: "Who else is applying for {{year}}?",
      known_applicants_help_text: "Optional.",
      contact_details_prompt: "Provide your contact details.",
      contact_details_help_text: "All fields are required."
    }.merge(overrides)
  end
end
