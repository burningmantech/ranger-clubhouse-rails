# frozen_string_literal: true

require "test_helper"

# Covers Issue 13: hold-resolution pages through /volunteer/:uuid
# (qualification-issue, pii-issue, why-ranger-question) and read-only status
# pages for every other status.
class VolunteerHoldPagesTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper
  include ActiveSupport::Testing::TimeHelpers
  include AuthenticationTestHelper

  setup do
    travel_to Time.zone.local(2026, 5, 15, 12, 0, 0)
    Rails.cache.clear
    Current.reset
    Setting.find_or_initialize_by(name: Setting::VOLUNTEER_APPLICATION_ENABLED).update!(value: "true")
  end

  teardown do
    travel_back
    Current.reset
    Rails.cache.clear
  end

  test "qualification-issue accepts an honest answer with no qualifying year and returns it to the coordinators" do
    application = create_held_application(
      status: ProspectiveApplication::STATUS_HOLD_QUALIFICATION_ISSUE, events_attended: "2012"
    )

    patch volunteer_application_path(id: application.uuid),
          params: { volunteer_vetting_form: { years: ["", "2012"] } }

    assert_redirected_to volunteer_application_path(id: application.uuid)
    assert_equal ProspectiveApplication::STATUS_PENDING, application.reload.status
    assert_equal "2012", application.events_attended
  end

  test "qualification-issue shows only event years, ignores ?step=, saves to pending with a log row, and ignores extra fields" do
    application = create_held_application(
      status: ProspectiveApplication::STATUS_HOLD_QUALIFICATION_ISSUE,
      events_attended: "2014",
      experience: ProspectiveApplication::EXPERIENCE_BRC1
    )

    # Even with ?step=why_volunteer, only the years attended hold page is shown.
    get volunteer_application_path(id: application.uuid, step: "why_volunteer")
    assert_response :success
    assert_select "[role=heading][aria-level='2']", text: "Confirm Your Event Attendance"
    assert_select "input[type=checkbox][name='volunteer_vetting_form[years][]']"
    assert_select "textarea[name='volunteer_application_form[why_volunteer]']", false
    assert_select "input[name='volunteer_application_form[first_name]']", false
    assert_select "main .btn-primary[value='Save and Send to the Volunteer Coordinators']", count: 1
    assert_no_match(/Question \d+ of 5/, main_text)
    assert_no_forbidden_words

    # A year the page does not offer returns 422 without changing status.
    patch volunteer_application_path(id: application.uuid),
          params: { volunteer_vetting_form: { years: ["", "1985"] } }
    assert_response :unprocessable_entity
    assert_select "#form-error-summary", text: /Only official Burning Man event years listed on this page/
    assert_equal ProspectiveApplication::STATUS_HOLD_QUALIFICATION_ISSUE, application.reload.status

    # Posting only another field's scope is refused (400) and changes nothing.
    patch volunteer_application_path(id: application.uuid, step: "why_volunteer"),
          params: { volunteer_application_form: { why_volunteer: "Tampered answer trying to overwrite why." } }
    assert_response :bad_request
    assert_equal "Original why answer with plenty of detail.", application.reload.why_volunteer

    # Posting valid years alongside tampered fields updates ONLY years + experience + status.
    assert_no_enqueued_emails do
      assert_difference -> { application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_UPDATED).count }, 1 do
        patch volunteer_application_path(id: application.uuid, step: "contact_details"),
              params: {
                status: ProspectiveApplication::STATUS_APPROVED,
                volunteer_vetting_form: { years: ["", "2019", "2024"] },
                volunteer_application_form: {
                  why_volunteer: "Tampered answer trying to overwrite why.",
                  first_name: "Tampered",
                  handles: "Hack1\nHack2\nHack3\nHack4\nHack5"
                }
              }
      end
    end

    assert_response :see_other
    assert_redirected_to volunteer_application_path(id: application.uuid)
    assert_equal "Event attendance saved. Your application is back with the Volunteer Coordinators for review.",
                 flash[:success]

    application.reload
    assert_equal ProspectiveApplication::STATUS_PENDING, application.status
    assert_equal "2019;2024", application.events_attended
    assert_equal ProspectiveApplication::EXPERIENCE_BRC2, application.experience
    assert_equal "Original why answer with plenty of detail.", application.why_volunteer
    assert_equal "Maya", application.first_name
    assert_equal "DustyFox\nPlayaOwl\nStarlight\nSunburst\nCompass", application.handles

    log = application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_UPDATED).order(:id).last
    assert_equal [ProspectiveApplication::STATUS_HOLD_QUALIFICATION_ISSUE, ProspectiveApplication::STATUS_PENDING],
                 log.data["status"]
    assert_equal ["2014", "2019;2024"], log.data["events_attended"]
    assert_nil log.person_id

    follow_redirect!
    assert_response :success
    assert_select "[role=heading][aria-level='2']", text: "Application Received"
  end

  test "pii-issue shows only contact details, saves to pending with a log row, leaves other fields and updated_by_person untouched" do
    vc = person(:active_ranger)
    vc_time = Time.zone.local(2026, 5, 10, 9, 30, 0)
    sign_in_as(vc)

    application = create_held_application(
      status: ProspectiveApplication::STATUS_HOLD_PII_ISSUE,
      approved_handle: "Moonbeam",
      street: "",
      phone: "",
      updated_by_person_id: vc.id,
      updated_by_person_at: vc_time
    )

    get volunteer_application_path(id: application.uuid, step: "why_volunteer")
    assert_response :success
    assert_select "[role=heading][aria-level='2']", text: "Update Your Contact Details"
    assert_includes main_text, "Street Address"
    assert_includes main_text, "Telephone number"
    assert_select "input[name='volunteer_application_form[first_name]'][value='Maya']"
    assert_select "textarea[name='volunteer_application_form[why_volunteer]']", false
    assert_select "input[type=checkbox][name='volunteer_vetting_form[years][]']", false
    assert_select "main .btn-primary[value='Save and Send to the Volunteer Coordinators']", count: 1
    assert_no_match(/#{Regexp.escape(vc.callsign)}/, main_text)
    assert_no_forbidden_words

    # Validation failure keeps typed values and leaves status on pii-issue.
    patch volunteer_application_path(id: application.uuid),
          params: { volunteer_application_form: valid_contact_params(phone: "bad-phone") }
    assert_response :unprocessable_entity
    assert_select "#form-error-summary", text: /Phone must be only a phone number/
    assert_select "input[name='volunteer_application_form[phone]'][value='bad-phone']"
    assert_equal ProspectiveApplication::STATUS_HOLD_PII_ISSUE, application.reload.status

    # Posting extra fields alongside valid contact details saves ONLY contact details + status.
    assert_no_enqueued_emails do
      assert_difference -> { application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_UPDATED).count }, 1 do
        patch volunteer_application_path(id: application.uuid, step: "why_volunteer"),
              params: {
                volunteer_application_form: valid_contact_params(
                  street: "456 Dust Blvd",
                  phone: "(775) 555-0188",
                  why_volunteer: "Tampered why answer.",
                  email: "hacker@example.com",
                  approved_handle: "HackedHandle",
                  status: ProspectiveApplication::STATUS_APPROVED
                ),
                volunteer_vetting_form: { years: ["2025"] }
              }
      end
    end

    assert_response :see_other
    assert_redirected_to volunteer_application_path(id: application.uuid)
    assert_equal "Contact details saved. Your application is back with the Volunteer Coordinators for review.",
                 flash[:success]

    application.reload
    assert_equal ProspectiveApplication::STATUS_PENDING, application.status
    assert_equal "456 Dust Blvd", application.street
    assert_equal "+17755550188", application.phone
    assert_equal "held.applicant@example.com", application.email
    assert_equal "Moonbeam", application.approved_handle
    assert_equal "Original why answer with plenty of detail.", application.why_volunteer
    assert_equal "2024", application.events_attended
    assert_equal vc.id, application.updated_by_person_id
    assert_equal vc_time, application.updated_by_person_at

    log = application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_UPDATED).order(:id).last
    assert_equal [ProspectiveApplication::STATUS_HOLD_PII_ISSUE, ProspectiveApplication::STATUS_PENDING],
                 log.data["status"]
    assert_equal ["", "456 Dust Blvd"], log.data["street"]
    assert_nil log.person_id

    follow_redirect!
    assert_response :success
    assert_select "[role=heading][aria-level='2']", text: "Application Received"
  end

  test "why-ranger-question shows only the why field, resets why_volunteer_review to unreviewed, sets pending, and leaks no VC notes" do
    vc = person(:active_ranger)
    application = create_held_application(
      status: ProspectiveApplication::STATUS_HOLD_WHY_RANGER_QUESTION,
      why_volunteer_review: ProspectiveApplication::WHY_VOLUNTEER_REVIEW_PROBLEM,
      assigned_person: vc
    )
    ProspectiveApplicationNote.create!(
      prospective_application: application,
      person: vc,
      type: ProspectiveApplicationNote::TYPE_VC_COMMENT,
      note: "Private VC note about this applicant"
    )

    get volunteer_application_path(id: application.uuid, step: "contact_details")
    assert_response :success
    assert_select "[role=heading][aria-level='2']", text: "Update Your Why Become a Ranger Answer"
    assert_select "textarea[name='volunteer_application_form[why_volunteer]']",
                  text: "Original why answer with plenty of detail."
    assert_select "input[name='volunteer_application_form[first_name]']", false
    assert_select "input[name='volunteer_application_form[handle_1]']", false
    assert_select "main .btn-primary[value='Save and Send to the Volunteer Coordinators']", count: 1
    assert_no_match(/Private VC note/, response.body)
    assert_no_match(/#{Regexp.escape(vc.callsign)}/, response.body)
    assert_no_forbidden_words

    # Too short answer is refused with 422 without changing status or review mark.
    patch volunteer_application_path(id: application.uuid),
          params: { volunteer_application_form: { why_volunteer: "Too short." } }
    assert_response :unprocessable_entity
    assert_select "#form-error-summary", text: /at least 20 characters/
    application.reload
    assert_equal ProspectiveApplication::STATUS_HOLD_WHY_RANGER_QUESTION, application.status
    assert_equal ProspectiveApplication::WHY_VOLUNTEER_REVIEW_PROBLEM, application.why_volunteer_review

    # Posting valid answer alongside tampered fields saves ONLY why_volunteer + status + why_volunteer_review.
    assert_no_enqueued_emails do
      assert_difference -> { application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_UPDATED).count }, 1 do
        patch volunteer_application_path(id: application.uuid),
              params: {
                volunteer_application_form: {
                  why_volunteer: "  I want to serve Black Rock City\n\n\n  with care and calm.  ",
                  first_name: "Tampered",
                  known_rangers: "Tampered Ranger",
                  handle_1: "TamperedOne"
                }
              }
      end
    end

    assert_response :see_other
    assert_redirected_to volunteer_application_path(id: application.uuid)
    assert_equal "Answer saved. Your application is back with the Volunteer Coordinators for review.",
                 flash[:success]

    application.reload
    assert_equal ProspectiveApplication::STATUS_PENDING, application.status
    assert_equal ProspectiveApplication::WHY_VOLUNTEER_REVIEW_UNREVIEWED, application.why_volunteer_review
    assert_equal "I want to serve Black Rock City\nwith care and calm.", application.why_volunteer
    assert_equal "Maya", application.first_name
    assert_equal "Firecracker", application.known_rangers
    assert_equal "DustyFox\nPlayaOwl\nStarlight\nSunburst\nCompass", application.handles

    log = application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_UPDATED).order(:id).last
    assert_equal [ProspectiveApplication::STATUS_HOLD_WHY_RANGER_QUESTION, ProspectiveApplication::STATUS_PENDING],
                 log.data["status"]
    assert_equal [ProspectiveApplication::WHY_VOLUNTEER_REVIEW_PROBLEM, ProspectiveApplication::WHY_VOLUNTEER_REVIEW_UNREVIEWED],
                 log.data["why_volunteer_review"]
    assert_nil log.person_id

    follow_redirect!
    assert_response :success
    assert_select "[role=heading][aria-level='2']", text: "Application Received"
  end

  test "if the status moved while a hold page was open, save_hold_step writes nothing" do
    application = create_held_application(
      status: ProspectiveApplication::STATUS_HOLD_WHY_RANGER_QUESTION,
      why_volunteer_review: ProspectiveApplication::WHY_VOLUNTEER_REVIEW_PROBLEM
    )
    ProspectiveApplication.where(id: application.id).update_all(status: ProspectiveApplication::STATUS_APPROVED)

    form = VolunteerApplicationForm.new(why_volunteer: "A valid updated answer that must not save after status moved.")

    assert_no_difference "ProspectiveApplicationLog.count" do
      result = form.save_hold_step(
        application,
        expected_status: ProspectiveApplication::STATUS_HOLD_WHY_RANGER_QUESTION,
        step: "why_volunteer",
        next_status: ProspectiveApplication::STATUS_PENDING,
        extra_attributes: { why_volunteer_review: ProspectiveApplication::WHY_VOLUNTEER_REVIEW_UNREVIEWED }
      )
      assert_equal :status_changed, result
    end

    application.reload
    assert_equal ProspectiveApplication::STATUS_APPROVED, application.status
    assert_equal "Original why answer with plenty of detail.", application.why_volunteer
    assert_equal ProspectiveApplication::WHY_VOLUNTEER_REVIEW_PROBLEM, application.why_volunteer_review
  end

  test "read-only statuses show the requested wording with no forms, no leaked notes or callsigns, and sign-in button for created" do
    vc = person(:active_ranger)

    expectations = {
      ProspectiveApplication::STATUS_HOLD_AGE_ISSUE => /meet the age requirement/i,
      ProspectiveApplication::STATUS_HOLD_RRN_CHECK => /Regional Ranger experience/i,
      ProspectiveApplication::STATUS_HANDLE_CHECK => /callsigns are being checked/i,
      ProspectiveApplication::STATUS_APPROVED => /account is being prepared/i,
      ProspectiveApplication::STATUS_CREATED => /Sign in to the Clubhouse/i,
      ProspectiveApplication::STATUS_REJECT_TOO_YOUNG => /We are sorry.*not able to move forward/i,
      ProspectiveApplication::STATUS_REJECT_UNQUALIFIED => /We are sorry.*not able to move forward/i,
      ProspectiveApplication::STATUS_REJECT_REGIONAL => /We are sorry.*not able to move forward/i,
      ProspectiveApplication::STATUS_REJECT_RETURNING_RANGER => /We are sorry.*not able to move forward/i,
      ProspectiveApplication::STATUS_DUPLICATE => /We are sorry.*not able to move forward/i,
      ProspectiveApplication::STATUS_REJECT_PRE_BONK => /application is on file/i,
      ProspectiveApplication::STATUS_REJECT_UBERBONKED => /application is on file/i
    }

    expectations.each_with_index do |(status, pattern), index|
      application = create_held_application(
        email: "readonly.#{index}@example.com",
        status:,
        assigned_person: vc
      )
      ProspectiveApplicationNote.create!(
        prospective_application: application,
        person: vc,
        type: ProspectiveApplicationNote::TYPE_VC_COMMENT,
        note: "Internal VC note #{index}"
      )

      get volunteer_application_path(id: application.uuid)
      assert_response :success
      assert_select "[role=heading][aria-level='2']", text: "Application Status"
      assert_select "main form", false
      assert_select "main a", text: /\AEdit\z/, count: 0
      assert_match pattern, main_text
      assert_no_match(/Internal VC note/, response.body)
      assert_no_match(/#{Regexp.escape(vc.callsign)}/, response.body)
      assert_no_match(/\b(pre-bonk|uberbonked|bonked|duplicate|rejected|pii-issue|age-issue|rrn-check|handle-check)\b/i,
                      main_text)
      assert_no_forbidden_words

      if status == ProspectiveApplication::STATUS_REJECT_PRE_BONK ||
         status == ProspectiveApplication::STATUS_REJECT_UBERBONKED
        assert_no_match(/sorry|declin|deni|closed|reject|bonk/i, main_text)
      end

      if status == ProspectiveApplication::STATUS_CREATED
        assert_select "main a.btn-primary[href=?]", root_path, text: /Sign In to the Clubhouse/, count: 1
      else
        assert_select "main a.btn-primary[href=?]", root_path, count: 0
      end

      # PATCH changes nothing on any read-only status.
      assert_no_difference "ProspectiveApplicationLog.count" do
        patch volunteer_application_path(id: application.uuid),
              params: { volunteer_application_form: { why_volunteer: "Should not save on read-only status." } }
      end
      assert_response :see_other
      assert_redirected_to volunteer_application_path(id: application.uuid)
      assert_equal "Original why answer with plenty of detail.", application.reload.why_volunteer
    end
  end

  test "more-handles shows five blank boxes and escaped rejected handles, refuses repeats, saves five new handles to handle-check, and keeps rejected history" do
    vc = person(:auditor_ranger)
    ensure_role(Role::VC_INTERFACE, "Volunteer Coordinator")
    grant_role(vc, Role::VC_INTERFACE)

    rejected_history = [
      {
        "rejected_at" => "2026-05-12 10:00:00",
        "handles" => ["Dusty Dawn", "<b>Sparkle</b>"],
        "message" => "<b>Dusty Dawn</b> is taken.\nTry something fresh.",
        "rejected_by_id" => vc.id
      }
    ]
    # Intentionally leave old handles populated to prove Adjust Status rows still start with 5 blank boxes.
    application = create_held_application(
      status: ProspectiveApplication::STATUS_MORE_HANDLES,
      handles: "LeftoverOne\nLeftoverTwo\nLeftoverThree\nLeftoverFour\nLeftoverFive",
      rejected_handles: rejected_history
    )

    get volunteer_application_path(id: application.uuid, step: "why_volunteer")
    assert_response :success
    assert_select "[role=heading][aria-level='2']", text: "Previously Considered Callsigns"
    assert_select "[role=heading][aria-level='2']", text: "New Callsigns"
    assert_select "main input[type=text]", count: 5
    VolunteerApplicationForm::HANDLE_ATTRIBUTES.each do |attr|
      input = assert_select("input[name='volunteer_application_form[#{attr}]']", count: 1).first
      assert_equal "", input["value"].to_s, "expected #{attr} to start blank"
    end
    assert_no_match(/LeftoverOne/, response.body)
    assert_select "textarea[name='volunteer_application_form[why_volunteer]']", false
    assert_select "main .btn-primary[value='Save and Send to the Volunteer Coordinators']", count: 1

    # Rejected handles and VC message are rendered as escaped plain text, never raw HTML or VC callsign.
    assert_includes response.body, "Dusty Dawn"
    assert_includes response.body, "&lt;b&gt;Sparkle&lt;/b&gt;"
    assert_no_match(/<b>Sparkle<\/b>/, response.body)
    assert_includes response.body, "&lt;b&gt;Dusty Dawn&lt;/b&gt; is taken.<br>Try something fresh."
    assert_no_match(/<b>Dusty Dawn<\/b>/, response.body)
    assert_no_match(/#{Regexp.escape(vc.callsign)}/, response.body)
    assert_no_forbidden_words

    # Repeating a rejected handle in different casing/punctuation is refused by box and name.
    patch volunteer_application_path(id: application.uuid),
          params: {
            volunteer_application_form: {
              handle_1: "DUSTY-DAWN!!",
              handle_2: "PlayaOwl",
              handle_3: "Starlight",
              handle_4: "Sunburst",
              handle_5: "Compass"
            }
          }
    assert_response :unprocessable_entity
    assert_select "#form-error-summary", text: /Callsign 1.*DUSTY-DAWN.*Dusty Dawn/
    assert_select "input[name='volunteer_application_form[handle_1]'][value='DUSTY-DAWN!!']"
    assert_equal ProspectiveApplication::STATUS_MORE_HANDLES, application.reload.status
    assert_equal "LeftoverOne\nLeftoverTwo\nLeftoverThree\nLeftoverFour\nLeftoverFive", application.handles

    # Five valid new handles (with tampered extra fields ignored) save, set handle-check, keep rejected history, log once, send no email.
    assert_no_enqueued_emails do
      assert_difference -> { application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_UPDATED).count }, 1 do
        patch volunteer_application_path(id: application.uuid, step: "contact_details"),
              params: {
                volunteer_application_form: {
                  handle_1: "DesertFox",
                  handle_2: "PlayaOwl",
                  handle_3: "Starlight",
                  handle_4: "Sunburst",
                  handle_5: "Compass",
                  why_volunteer: "Tampered why answer.",
                  first_name: "Tampered",
                  status: ProspectiveApplication::STATUS_APPROVED
                }
              }
      end
    end

    assert_response :see_other
    assert_redirected_to volunteer_application_path(id: application.uuid)
    assert_equal "Callsigns saved. Your new callsigns are with the Volunteer Coordinators for review.",
                 flash[:success]

    application.reload
    assert_equal ProspectiveApplication::STATUS_HANDLE_CHECK, application.status
    assert_equal "DesertFox\nPlayaOwl\nStarlight\nSunburst\nCompass", application.handles
    assert_equal rejected_history, application.rejected_handles
    assert_equal "Original why answer with plenty of detail.", application.why_volunteer
    assert_equal "Maya", application.first_name

    log = application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_UPDATED).order(:id).last
    assert_equal [ProspectiveApplication::STATUS_MORE_HANDLES, ProspectiveApplication::STATUS_HANDLE_CHECK],
                 log.data["status"]
    assert_nil log.person_id

    # Following the redirect shows the read-only handle-check page.
    follow_redirect!
    assert_response :success
    assert_select "[role=heading][aria-level='2']", text: "Application Status"
    assert_includes main_text, "callsigns are being checked"
    assert_select "main form", false

    # VC review page shows the five new handles in Callsign Processing and keeps the rejected history.
    sign_in_as(vc)
    get vc_application_path(application)
    assert_response :success
    assert_select "#stage-callsign[open]"
    %w[DesertFox PlayaOwl Starlight Sunburst Compass].each do |handle|
      assert_select "#stage-callsign li", text: /#{handle}/
    end
    assert_select "#stage-callsign", text: /Dusty Dawn/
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

  def create_held_application(**overrides)
    ProspectiveApplication.create!(
      {
        email: "held.applicant@example.com",
        year: 2026,
        status: ProspectiveApplication::STATUS_HOLD_QUALIFICATION_ISSUE,
        events_attended: "2024",
        is_over_18: true,
        experience: ProspectiveApplication::EXPERIENCE_BRC1,
        why_volunteer: "Original why answer with plenty of detail.",
        why_volunteer_review: ProspectiveApplication::WHY_VOLUNTEER_REVIEW_OKAY,
        handles: "DustyFox\nPlayaOwl\nStarlight\nSunburst\nCompass",
        known_rangers: "Firecracker",
        known_applicants: "River Stone",
        first_name: "Maya",
        last_name: "Sandstorm",
        street: "123 Playa Way",
        city: "Reno",
        state: "NV",
        postal_code: "89501",
        country: "US",
        phone: "+17755550199",
        prospective_questionnaire: prospective_questionnaire(:active_default)
      }.merge(overrides)
    )
  end

  def valid_contact_params(**overrides)
    {
      first_name: "Maya",
      last_name: "Sandstorm",
      street: "123 Playa Way",
      city: "Reno",
      state: "NV",
      postal_code: "89501",
      country: "US",
      phone: "(775) 555-0199"
    }.merge(overrides)
  end

  def main_text
    Nokogiri::HTML5.parse(response.body).at_css("main")&.text.to_s.squish
  end

  def assert_no_forbidden_words
    assert_no_match(/\b(work|working|job|jobs|employee|employees|staff)\b/i, main_text)
  end
end
