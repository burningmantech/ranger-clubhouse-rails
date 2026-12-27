# frozen_string_literal: true

require "test_helper"

# Covers Part 3 (first four questions) of the public volunteer application at
# GET/PATCH /volunteer/:uuid.
class VolunteerApplicationQuestionsTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper
  include ActiveSupport::Testing::TimeHelpers
  include AuthenticationTestHelper
  include CacheTestHelper

  setup do
    Rails.cache.clear
    Current.reset
    Setting.find_or_initialize_by(name: Setting::VOLUNTEER_APPLICATION_ENABLED).update!(value: "true")
  end

  teardown do
    travel_back
    Current.reset
    Rails.cache.clear
  end

  test "each of the four questions saves its own answer and advances to the next, ending at the contact placeholder" do
    application = create_application

    # Question 1: Why Become a Ranger
    get volunteer_application_path(id: application.uuid)
    assert_response :success
    assert_part3_chrome(question_number: 1, heading: "Why Become a Ranger")
    assert_includes main_text, "Why do you wish to become a Ranger?"
    assert_includes main_text, "Please provide at least one to two sentences (minimum 20 characters)."
    assert_select "main .btn-primary[value='Save and Continue']", count: 1
    assert_select "main a.btn-secondary", false
    assert_no_forbidden_words

    patch volunteer_application_path(id: application.uuid, step: "why_volunteer"),
          params: { volunteer_application_form: {
            why_volunteer: "  I want to support   my community\n\n\n  on the playa.  "
          } }
    assert_response :see_other
    assert_redirected_to volunteer_application_path(id: application.uuid, step: "handles")
    assert_equal "I want to support my community\non the playa.", application.reload.why_volunteer

    # Question 2: Callsigns
    follow_redirect!
    assert_response :success
    assert_part3_chrome(question_number: 2, heading: "Callsigns")
    assert_includes main_text, "Provide five callsigns for your possible Ranger handle."
    assert_includes main_text, "delicate and sensitive situations"
    assert_select "main input[type=text]", count: 5
    assert_select "main .btn-primary[value='Save and Continue']", count: 1
    assert_select "main a.btn-secondary[href=?]",
                  volunteer_application_path(id: application.uuid, step: "why_volunteer"),
                  text: /Back to Why Become a Ranger/
    assert_no_forbidden_words

    patch volunteer_application_path(id: application.uuid, step: "handles"),
          params: { volunteer_application_form: {
            handle_1: "Spider-Man",
            handle_2: "O'Neil",
            handle_3: "Hawk!!",
            handle_4: "Dr. Pepper",
            handle_5: "Moonbeam"
          } }
    assert_response :see_other
    assert_redirected_to volunteer_application_path(id: application.uuid, step: "known_rangers")
    assert_equal "Spider-Man\nO'Neil\nHawk\nDr. Pepper\nMoonbeam", application.reload.handles

    # Question 3: Rangers You Know
    follow_redirect!
    assert_response :success
    assert_part3_chrome(question_number: 3, heading: "Rangers You Know")
    assert_includes main_text, "What Burning Man Rangers do you know, if any?"
    assert_select "main .btn-primary[value='Save and Continue']", count: 1
    assert_select "main a.btn-secondary[href=?]",
                  volunteer_application_path(id: application.uuid, step: "handles"),
                  text: /Back to Callsigns/
    assert_no_forbidden_words

    patch volunteer_application_path(id: application.uuid, step: "known_rangers"),
          params: { volunteer_application_form: { known_rangers: "Dusty,,, Moonbeam!!" } }
    assert_response :see_other
    assert_redirected_to volunteer_application_path(id: application.uuid, step: "known_applicants")
    assert_equal "Dusty, Moonbeam!", application.reload.known_rangers

    # Question 4: Other Applicants You Know
    follow_redirect!
    assert_response :success
    assert_part3_chrome(question_number: 4, heading: "Other Applicants You Know")
    assert_includes main_text, "Do you know anyone else applying to the Rangers for the 2026 application year, if any?"
    assert_select "main .btn-primary[value='Save and Continue']", count: 1
    assert_select "main a.btn-secondary[href=?]",
                  volunteer_application_path(id: application.uuid, step: "known_rangers"),
                  text: /Back to Rangers You Know/
    assert_no_forbidden_words

    patch volunteer_application_path(id: application.uuid, step: "known_applicants"),
          params: { volunteer_application_form: { known_applicants: "River,,, Stone..." } }
    assert_response :see_other
    assert_redirected_to volunteer_application_path(id: application.uuid, step: "contact_details")
    assert_equal "River, Stone.", application.reload.known_applicants

    # Question 5: Contact Details placeholder
    follow_redirect!
    assert_response :success
    assert_part3_chrome(question_number: 5, heading: "Contact Details")
    assert_select "main a.btn-secondary[href=?]",
                  volunteer_application_path(id: application.uuid, step: "known_applicants"),
                  text: /Back to Other Applicants You Know/
    assert_no_forbidden_words
  end

  test "a 19-character why answer is refused with 422, scroll-to-top, fix message, and typed text kept" do
    application = create_application
    nineteen = "I want to help BRC."
    assert_equal 19, nineteen.length

    patch volunteer_application_path(id: application.uuid, step: "why_volunteer"),
          params: { volunteer_application_form: { why_volunteer: nineteen } }

    assert_response :unprocessable_entity
    assert_select "[data-controller=scroll-to-top]"
    assert_select "#form-error-summary", text: /at least 20 characters.*Add a bit more detail/
    assert_select "textarea[name='volunteer_application_form[why_volunteer]']", text: nineteen
    assert_equal "", application.reload.why_volunteer
  end

  test "duplicate, short, and Ranger handles are refused with 422, scroll-to-top, named boxes, and typed text kept" do
    application = create_application(why_volunteer: "I want to help keep Black Rock City safe.")

    # Duplicate normalized handle
    patch volunteer_application_path(id: application.uuid, step: "handles"),
          params: { volunteer_application_form: {
            handle_1: "Spider-Man",
            handle_2: "O'Neil",
            handle_3: "Spiderman",
            handle_4: "Hawk!!",
            handle_5: "Moonbeam"
          } }
    assert_response :unprocessable_entity
    assert_select "[data-controller=scroll-to-top]"
    assert_select "#form-error-summary", text: /Callsign 3 is the same as Callsign 1/
    assert_select "input[name='volunteer_application_form[handle_1]'][value='Spider-Man']"
    assert_select "input[name='volunteer_application_form[handle_3]'][value='Spiderman']"
    assert_equal "", application.reload.handles

    # Short handle and handle containing "Ranger"
    patch volunteer_application_path(id: application.uuid, step: "handles"),
          params: { volunteer_application_form: {
            handle_1: "Al",
            handle_2: "Lone Ranger",
            handle_3: "Hawk",
            handle_4: "O'Neil",
            handle_5: "Moonbeam"
          } }
    assert_response :unprocessable_entity
    assert_select "[data-controller=scroll-to-top]"
    assert_select "#form-error-summary", text: /Callsign 1 must have at least four letters or numbers/
    assert_select "#form-error-summary", text: /Callsign 2 cannot include the word "Ranger"/
    assert_select "input[name='volunteer_application_form[handle_1]'][value='Al']"
    assert_select "input[name='volunteer_application_form[handle_2]'][value='Lone Ranger']"
    assert_equal "", application.reload.handles
  end

  test "both optional questions accept blank answers, store empty strings, and refuse over-255-character answers" do
    application = create_application(
      why_volunteer: "I want to help keep Black Rock City safe.",
      handles: "Spider-Man\nO'Neil\nHawk\nDr. Pepper\nMoonbeam"
    )

    # Blank known_rangers moves to known_applicants and stores "".
    patch volunteer_application_path(id: application.uuid, step: "known_rangers"),
          params: { volunteer_application_form: { known_rangers: "   " } }
    assert_response :see_other
    assert_redirected_to volunteer_application_path(id: application.uuid, step: "known_applicants")
    assert_equal "", application.reload.known_rangers

    # Blank known_applicants moves to contact_details and stores "".
    patch volunteer_application_path(id: application.uuid, step: "known_applicants"),
          params: { volunteer_application_form: { known_applicants: "" } }
    assert_response :see_other
    assert_redirected_to volunteer_application_path(id: application.uuid, step: "contact_details")
    assert_equal "", application.reload.known_applicants

    # Over-long known_rangers (> 255) is refused at 422 and never hits the database.
    too_long = "Dusty " * 50
    patch volunteer_application_path(id: application.uuid, step: "known_rangers"),
          params: { volunteer_application_form: { known_rangers: too_long } }
    assert_response :unprocessable_entity
    assert_select "[data-controller=scroll-to-top]"
    assert_select "#form-error-summary", text: /Rangers You Know must be 255 characters or fewer/
    assert_select "input[name='volunteer_application_form[known_rangers]'][value=?]", too_long

    # Over-long known_applicants (> 255) is refused at 422 and never hits the database.
    patch volunteer_application_path(id: application.uuid, step: "known_applicants"),
          params: { volunteer_application_form: { known_applicants: too_long } }
    assert_response :unprocessable_entity
    assert_select "[data-controller=scroll-to-top]"
    assert_select "#form-error-summary", text: /Other Applicants You Know must be 255 characters or fewer/
    assert_select "input[name='volunteer_application_form[known_applicants]'][value=?]", too_long
  end

  test "reopening the bare link lands on the step after the last answered question without session state" do
    application = create_application(
      why_volunteer: "I want to help keep Black Rock City safe.",
      handles: "Spider-Man\nO'Neil\nHawk\nDr. Pepper\nMoonbeam"
    )

    # Fresh request with no session lands on Question 3 (known_rangers).
    get volunteer_application_path(id: application.uuid)
    assert_response :success
    assert_part3_chrome(question_number: 3, heading: "Rangers You Know")

    # Going back to an earlier question via ?step= pre-fills saved answers.
    get volunteer_application_path(id: application.uuid, step: "handles")
    assert_response :success
    assert_part3_chrome(question_number: 2, heading: "Callsigns")
    assert_select "input[name='volunteer_application_form[handle_1]'][value='Spider-Man']"
    assert_select "input[name='volunteer_application_form[handle_5]'][value='Moonbeam']"

    # After answering Question 3, reopening bare link lands on Question 4.
    application.update!(known_rangers: "Dusty Trails")
    get volunteer_application_path(id: application.uuid)
    assert_response :success
    assert_part3_chrome(question_number: 4, heading: "Other Applicants You Know")

    # After answering Question 4, reopening bare link lands on Question 5 placeholder.
    application.update!(known_applicants: "River Stone")
    get volunteer_application_path(id: application.uuid)
    assert_response :success
    assert_part3_chrome(question_number: 5, heading: "Contact Details")
  end

  test "skipping ahead past an unanswered required question redirects back to that required question" do
    application = create_application

    get volunteer_application_path(id: application.uuid, step: "known_rangers")
    assert_redirected_to volunteer_application_path(id: application.uuid, step: "why_volunteer")

    patch volunteer_application_path(id: application.uuid, step: "known_rangers"),
          params: { volunteer_application_form: { known_rangers: "Dusty Trails" } }
    assert_response :see_other
    assert_redirected_to volunteer_application_path(id: application.uuid, step: "why_volunteer")
    assert_equal "", application.reload.known_rangers
  end

  test "prompts and help text come from the application's questionnaire version and interpolate the intake year" do
    draft = prospective_questionnaire(:inactive_draft)
    application = create_application(
      year: 2027,
      prospective_questionnaire: draft,
      why_volunteer: "I want to help keep Black Rock City safe.",
      handles: "Spider-Man\nO'Neil\nHawk\nDr. Pepper\nMoonbeam"
    )

    get volunteer_application_path(id: application.uuid, step: "why_volunteer")
    assert_response :success
    assert_includes main_text, "Tell us why you want to become a Black Rock Ranger."
    assert_includes main_text, "Write at least two sentences."

    get volunteer_application_path(id: application.uuid, step: "known_applicants")
    assert_response :success
    assert_includes main_text, "Who else do you know applying for 2027?"
    assert_includes main_text, "Optional. Separate names with commas."
    assert_no_match(/\{\{year\}\}/, response.body)
  end

  test "statuses other than complete-application, pending, queued, and hold pages show no Edit links and ignore PATCH saves" do
    [
      ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY,
      ProspectiveApplication::STATUS_HANDLE_CHECK,
      ProspectiveApplication::STATUS_APPROVED,
      ProspectiveApplication::STATUS_CREATED,
      ProspectiveApplication::STATUS_HOLD_AGE_ISSUE,
      ProspectiveApplication::STATUS_HOLD_RRN_CHECK,
      ProspectiveApplication::STATUS_REJECT_PRE_BONK
    ].each_with_index do |status, index|
      application = create_application(
        email: "other.status.#{index}@example.com",
        status: status,
        events_attended: "2024",
        why_volunteer: "Original saved answer that must stay unchanged.",
        handles: "Spider-Man\nO'Neil\nHawk\nDr. Pepper\nMoonbeam",
        first_name: "Original"
      )

      get volunteer_application_path(id: application.uuid)
      assert_response :success
      assert_select "[role=heading][aria-level='2']", text: /Application Status/
      assert_select "main a", text: /\AEdit\z/, count: 0
      assert_select "main form", false

      get volunteer_application_path(id: application.uuid, step: "why_volunteer")
      assert_response :success
      assert_select "[role=heading][aria-level='2']", text: /Application Status/
      assert_select "main form", false
      assert_no_match(/Question 1 of 5/, response.body)

      patch volunteer_application_path(id: application.uuid, step: "why_volunteer"),
            params: { volunteer_application_form: { why_volunteer: "Attempted overwrite of a non-editable application." } }
      assert_response :see_other
      assert_redirected_to volunteer_application_path(id: application.uuid)
      assert_equal "Original saved answer that must stay unchanged.", application.reload.why_volunteer

      patch volunteer_application_path(id: application.uuid, step: "events_attended"),
            params: { volunteer_vetting_form: { years: ["2025"] } }
      assert_response :see_other
      assert_redirected_to volunteer_application_path(id: application.uuid)
      assert_equal "2024", application.reload.events_attended

      patch volunteer_application_path(id: application.uuid, step: "contact_details"),
            params: { volunteer_application_form: valid_contact_params(first_name: "Tampered") }
      assert_response :see_other
      assert_redirected_to volunteer_application_path(id: application.uuid)
      assert_equal "Original", application.reload.first_name
    end
  end

  test "submitting contact details on July 1 sets pending for this year, logs the status change, emails a receipt, and shows Application Received" do
    travel_to Time.zone.local(2026, 7, 1, 15, 0, 0) do
      application = create_ready_to_submit_application(year: 2026)

      get volunteer_application_path(id: application.uuid, step: "contact_details")
      assert_response :success
      assert_part3_chrome(question_number: 5, heading: "Contact Details")
      assert_select "main .btn-primary[value='Submit Application']", count: 1
      assert_select "input[type=hidden][name='submit_application'][value='1']"
      assert_no_forbidden_words

      assert_enqueued_emails 1 do
        assert_difference -> { application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_UPDATED).count }, 1 do
          patch volunteer_application_path(id: application.uuid, step: "contact_details"),
                params: { submit_application: "1", volunteer_application_form: valid_contact_params }
        end
      end
      assert_enqueued_email_with ProspectiveApplication::ApplicationReceivedMailer, :notify, args: [{ application: }]

      assert_response :see_other
      assert_redirected_to volunteer_application_path(id: application.uuid)

      application.reload
      assert_equal ProspectiveApplication::STATUS_PENDING, application.status
      assert_equal 2026, application.year
      assert_equal "Maya", application.first_name
      assert_equal "Sandstorm", application.last_name
      assert_equal "123 Playa Way", application.street
      assert_equal "Reno", application.city
      assert_equal "NV", application.state
      assert_equal "89501", application.postal_code
      assert_equal "US", application.country
      assert_equal "+17755550199", application.phone

      log = application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_UPDATED).order(:id).last
      assert_equal [ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION, ProspectiveApplication::STATUS_PENDING],
                   log.data["status"]
      assert_nil log.person_id

      follow_redirect!
      assert_response :success
      assert_select "[role=heading][aria-level='2']", text: /Application Received/
      assert_includes main_text, "Your application for the 2026 Burning Man event has been received."
      assert_includes main_text, "The Volunteer Coordinators will be in touch by email."
      assert_select "main a[href=?]", volunteer_application_path(id: application.uuid, step: "events_attended")
      assert_select "main a[href=?]", volunteer_application_path(id: application.uuid, step: "why_volunteer")
      assert_select "main a[href=?]", volunteer_application_path(id: application.uuid, step: "handles")
      assert_select "main a[href=?]", volunteer_application_path(id: application.uuid, step: "known_rangers")
      assert_select "main a[href=?]", volunteer_application_path(id: application.uuid, step: "known_applicants")
      assert_select "main a[href=?]", volunteer_application_path(id: application.uuid, step: "contact_details")
      assert_includes main_text, "(775) 555-0199"
      assert_includes main_text, "United States"
      assert_no_forbidden_words
    end
  end

  test "submitting on July 2 sets queued for next year, emails one receipt, and Application Received names March 1 of that year" do
    travel_to Time.zone.local(2026, 7, 2, 10, 0, 0) do
      application = create_ready_to_submit_application(year: 2027)

      # The second press comes from a tab left open, and must not send a second receipt.
      assert_enqueued_emails 1 do
        2.times do
          patch volunteer_application_path(id: application.uuid, step: "contact_details"),
                params: { submit_application: "1", volunteer_application_form: valid_contact_params }
        end
      end
      assert_enqueued_email_with ProspectiveApplication::ApplicationReceivedMailer, :notify, args: [{ application: }]

      assert_response :see_other
      assert_redirected_to volunteer_application_path(id: application.uuid)

      application.reload
      assert_equal ProspectiveApplication::STATUS_QUEUED, application.status
      assert_equal 2027, application.year

      follow_redirect!
      assert_response :success
      assert_select "[role=heading][aria-level='2']", text: /Application Received/
      assert_includes main_text, "Your application for the 2027 Burning Man event has been received."
      assert_includes main_text, "Review begins March 1, 2027."
      assert_no_forbidden_words
    end
  end

  test "an application begun June 30 and submitted July 3 is queued for next year" do
    application = nil
    travel_to Time.zone.local(2026, 6, 30, 18, 0, 0) do
      application = create_ready_to_submit_application(year: IntakeCycle.year_for)
      assert_equal 2026, application.year
    end

    travel_to Time.zone.local(2026, 7, 3, 9, 0, 0) do
      patch volunteer_application_path(id: application.uuid, step: "contact_details"),
            params: { submit_application: "1", volunteer_application_form: valid_contact_params }

      assert_response :see_other
      application.reload
      assert_equal ProspectiveApplication::STATUS_QUEUED, application.status
      assert_equal 2027, application.year

      log = application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_UPDATED).order(:id).last
      assert_equal [2026, 2027], log.data["year"]
      assert_equal [ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION, ProspectiveApplication::STATUS_QUEUED],
                   log.data["status"]
    end
  end

  test "a second press of Submit Application changes nothing after status has moved to pending" do
    travel_to Time.zone.local(2026, 5, 15, 12, 0, 0) do
      application = create_ready_to_submit_application(year: 2026)

      patch volunteer_application_path(id: application.uuid, step: "contact_details"),
            params: { submit_application: "1", volunteer_application_form: valid_contact_params(first_name: "Maya") }
      assert_response :see_other
      assert_equal ProspectiveApplication::STATUS_PENDING, application.reload.status

      assert_no_difference "ProspectiveApplicationLog.count" do
        patch volunteer_application_path(id: application.uuid, step: "contact_details"),
              params: {
                submit_application: "1",
                volunteer_application_form: valid_contact_params(first_name: "SecondPress")
              }
      end

      assert_response :see_other
      assert_redirected_to volunteer_application_path(id: application.uuid)
      assert_equal "Maya", application.reload.first_name
      assert_equal ProspectiveApplication::STATUS_PENDING, application.status
      assert_nil flash[:success]
    end
  end

  test "contact details validation failures return 422, keep typed text, and refuse invalid phone or missing state" do
    application = create_ready_to_submit_application(year: 2026)

    patch volunteer_application_path(id: application.uuid, step: "contact_details"),
          params: {
            submit_application: "1",
            volunteer_application_form: valid_contact_params(
              first_name: "Maya",
              state: "",
              phone: "555-1234"
            )
          }

    assert_response :unprocessable_entity
    assert_select "[data-controller=scroll-to-top]"
    assert_select "#form-error-summary", text: /Select your state/
    assert_select "#form-error-summary", text: /Phone must be only a phone number/
    assert_select "input[name='volunteer_application_form[first_name]'][value='Maya']"
    assert_select "input[name='volunteer_application_form[phone]'][value='555-1234']"
    assert_equal ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION, application.reload.status
  end

  test "country without states stores an empty string and Application Received escapes HTML and keeps reason line breaks" do
    travel_to Time.zone.local(2026, 5, 15, 12, 0, 0) do
      application = create_ready_to_submit_application(
        year: 2026,
        why_volunteer: "<b>First line</b>\nSecond line for Burning Man.",
        known_rangers: "",
        known_applicants: ""
      )

      patch volunteer_application_path(id: application.uuid, step: "contact_details"),
            params: {
              submit_application: "1",
              volunteer_application_form: valid_contact_params(
                country: "GB",
                state: "CA",
                street: "10 Downing Street",
                city: "London",
                postal_code: "SW1A 2AA",
                phone: "0121 496 0497"
              )
            }

      assert_response :see_other
      application.reload
      assert_equal "", application.state
      assert_equal "GB", application.country
      assert_equal "+441214960497", application.phone

      follow_redirect!
      assert_response :success
      assert_includes response.body, "&lt;b&gt;First line&lt;/b&gt;<br>Second line for Burning Man."
      assert_no_match(/<b>First line<\/b>/, response.body)
      assert_includes main_text, "+44 121 496 0497"
      assert_includes main_text, "United Kingdom"
      # Both blank optional answers render via value_or_dash ("—").
      assert_select "section", text: /Rangers You Know.*\u2014/m
      assert_select "section", text: /Other Applicants You Know.*\u2014/m
    end
  end

  test "every answer on Application Received including years attended can be edited while pending or queued without changing status or year" do
    travel_to Time.zone.local(2026, 5, 15, 12, 0, 0) do
      [
        [ProspectiveApplication::STATUS_PENDING, 2026],
        [ProspectiveApplication::STATUS_QUEUED, 2027]
      ].each do |initial_status, initial_year|
        application = create_ready_to_submit_application(
          email: "edit.#{initial_status}@example.com",
          status: initial_status,
          year: initial_year,
          events_attended: "2024",
          experience: ProspectiveApplication::EXPERIENCE_BRC1,
          first_name: "Maya",
          last_name: "Sandstorm",
          street: "123 Playa Way",
          city: "Reno",
          state: "NV",
          postal_code: "89501",
          country: "US",
          phone: "+17755550199"
        )

        # 1. Edit Years Attended (needs a qualifying year; 2020 alone is not one)
        get volunteer_application_path(id: application.uuid, step: "events_attended")
        assert_response :success
        assert_select "main .btn-primary[value='Save and Return']", count: 1
        assert_select "main a.btn-secondary[href=?]", volunteer_application_path(id: application.uuid),
                      text: /Back to Application Received/
        assert_no_match(/Question \d+ of 5/, response.body)

        patch volunteer_application_path(id: application.uuid, step: "events_attended"),
              params: { volunteer_vetting_form: { years: ["", "2020"] } }
        assert_response :unprocessable_entity
        assert_select "#form-error-summary", text: /Select at least one Burning Man event you attended/

        patch volunteer_application_path(id: application.uuid, step: "events_attended"),
              params: { volunteer_vetting_form: { years: ["", "2019", "2024"] } }
        assert_response :see_other
        assert_redirected_to volunteer_application_path(id: application.uuid)
        assert_equal "Answer saved.", flash[:success]
        application.reload
        assert_equal "2019;2024", application.events_attended
        assert_equal ProspectiveApplication::EXPERIENCE_BRC2, application.experience
        assert_equal initial_status, application.status
        assert_equal initial_year, application.year

        # 2. Edit Why Become a Ranger
        get volunteer_application_path(id: application.uuid, step: "why_volunteer")
        assert_response :success
        assert_select "main .btn-primary[value='Save and Return']", count: 1
        assert_select "main a.btn-secondary[href=?]", volunteer_application_path(id: application.uuid),
                      text: /Back to Application Received/

        patch volunteer_application_path(id: application.uuid, step: "why_volunteer"),
              params: { volunteer_application_form: { why_volunteer: "Updated reason to volunteer in Black Rock City." } }
        assert_response :see_other
        assert_redirected_to volunteer_application_path(id: application.uuid)
        assert_equal "Answer saved.", flash[:success]
        assert_equal "Updated reason to volunteer in Black Rock City.", application.reload.why_volunteer
        assert_equal initial_status, application.status
        assert_equal initial_year, application.year

        # 3. Edit Callsigns
        get volunteer_application_path(id: application.uuid, step: "handles")
        assert_response :success
        assert_select "main .btn-primary[value='Save and Return']", count: 1

        patch volunteer_application_path(id: application.uuid, step: "handles"),
              params: { volunteer_application_form: {
                handle_1: "Sunburst",
                handle_2: "Starlight",
                handle_3: "DustDevil",
                handle_4: "PlayaFox",
                handle_5: "Compass"
              } }
        assert_response :see_other
        assert_equal "Answer saved.", flash[:success]
        assert_equal "Sunburst\nStarlight\nDustDevil\nPlayaFox\nCompass", application.reload.handles

        # 4. Edit Rangers You Know
        patch volunteer_application_path(id: application.uuid, step: "known_rangers"),
              params: { volunteer_application_form: { known_rangers: "Firecracker, Dusty" } }
        assert_response :see_other
        assert_equal "Answer saved.", flash[:success]
        assert_equal "Firecracker, Dusty", application.reload.known_rangers

        # 5. Edit Other Applicants You Know
        patch volunteer_application_path(id: application.uuid, step: "known_applicants"),
              params: { volunteer_application_form: { known_applicants: "River Stone" } }
        assert_response :see_other
        assert_equal "Answer saved.", flash[:success]
        assert_equal "River Stone", application.reload.known_applicants

        # 6. Edit Contact Details
        get volunteer_application_path(id: application.uuid, step: "contact_details")
        assert_response :success
        assert_select "main .btn-primary[value='Save and Return']", count: 1
        assert_select "input[name='submit_application']", false

        patch volunteer_application_path(id: application.uuid, step: "contact_details"),
              params: {
                volunteer_application_form: valid_contact_params(
                  first_name: "Elena",
                  country: "CA",
                  state: "BC",
                  city: "Vancouver",
                  postal_code: "V6B 1A1",
                  phone: "+1 604 555 0199"
                )
              }
        assert_response :see_other
        assert_redirected_to volunteer_application_path(id: application.uuid)
        assert_equal "Answer saved.", flash[:success]

        application.reload
        assert_equal "Elena", application.first_name
        assert_equal "CA", application.country
        assert_equal "BC", application.state
        assert_equal "+16045550199", application.phone
        assert_equal initial_status, application.status
        assert_equal initial_year, application.year
      end
    end
  end

  test "a signed-in VC saving through the applicant link leaves updated_by_person untouched and shows no signed-in chrome" do
    vc = person(:active_ranger)
    vc_time = Time.zone.local(2026, 5, 10, 9, 30, 0)
    sign_in_as(vc)

    application = create_application(
      updated_by_person_id: vc.id,
      updated_by_person_at: vc_time
    )

    patch volunteer_application_path(id: application.uuid, step: "why_volunteer"),
          params: { volunteer_application_form: {
            why_volunteer: "I want to volunteer and support Black Rock City."
          } }

    assert_response :see_other
    assert_equal "no-referrer", response.headers["Referrer-Policy"]
    assert_equal "noindex", response.headers["X-Robots-Tag"]
    assert_includes response.headers["Cache-Control"], "no-store"

    application.reload
    assert_equal "I want to volunteer and support Black Rock City.", application.why_volunteer
    assert_equal vc.id, application.updated_by_person_id
    assert_equal vc_time, application.updated_by_person_at

    app_log = application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_UPDATED).last
    assert_not_nil app_log
    assert_nil app_log.person_id

    action_log = ActionLog.where(event: "prospective-application-update").order(:id).last
    assert_not_nil action_log
    assert_nil action_log.person_id

    follow_redirect!
    assert_response :success
    assert_select "nav[aria-label='Main navigation']", false
  end

  test "30 saves a minute are allowed and the 31st is refused with 429 rate_limited page" do
    application = create_application

    with_cache_store do
      30.times do
        patch volunteer_application_path(id: application.uuid, step: "why_volunteer"),
              params: { volunteer_application_form: { why_volunteer: "Too short" } }
        assert_response :unprocessable_entity
      end

      patch volunteer_application_path(id: application.uuid, step: "why_volunteer"),
            params: { volunteer_application_form: { why_volunteer: "Too short" } }
      assert_response :too_many_requests
      assert_select "[role=heading][aria-level='2']", text: /Too Many Attempts/
      assert_match(/Wait a minute/, response.body)

      # GET /volunteer/:id uses its own rate limit counter and still succeeds.
      get volunteer_application_path(id: application.uuid)
      assert_response :success
    end
  end

  test "PATCH with unknown UUID answers 404, closed switch redirects 303, and malformed params answer 400" do
    assert_no_difference "ErrorLog.count" do
      patch volunteer_application_path(id: SecureRandom.uuid_v7, step: "why_volunteer"),
            params: { volunteer_application_form: { why_volunteer: "I want to support Black Rock City as a Ranger." } }
    end
    assert_response :not_found
    assert_select "[role=heading][aria-level='2']", text: /Application Not Found/

    application = create_application
    patch volunteer_application_path(id: application.uuid, step: "why_volunteer"), params: {}
    assert_response :bad_request

    Setting.find_or_initialize_by(name: Setting::VOLUNTEER_APPLICATION_ENABLED).update!(value: "false")
    patch volunteer_application_path(id: application.uuid, step: "why_volunteer"),
          params: { volunteer_application_form: { why_volunteer: "I want to support Black Rock City as a Ranger." } }
    assert_response :see_other
    assert_redirected_to volunteer_path
    assert_equal "", application.reload.why_volunteer
  end

  private

  def create_application(**overrides)
    ProspectiveApplication.create!(
      {
        email: "part3.applicant@example.com",
        year: 2026,
        status: ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION,
        prospective_questionnaire: prospective_questionnaire(:active_default)
      }.merge(overrides)
    )
  end

  def create_ready_to_submit_application(**overrides)
    create_application(
      **{
        events_attended: "2024",
        is_over_18: true,
        experience: ProspectiveApplication::EXPERIENCE_BRC1,
        why_volunteer: "I want to help keep Black Rock City safe and welcoming.",
        handles: "Spider-Man\nO'Neil\nHawk\nDr. Pepper\nMoonbeam"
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

  def assert_part3_chrome(question_number:, heading:)
    assert_select "nav[aria-label='Application progress'] span[aria-current='step']", text: /3\. Your Application/
    assert_select "nav[aria-label='Application progress'] i.fa-check", count: 2
    assert_includes main_text, "Question #{question_number} of 5"
    assert_select "[role=progressbar][aria-label=?]", "Question #{question_number} of 5"
    assert_includes main_text, "Each answer is saved when you continue. The link in your email brings you back here."
    assert_select "[role=heading][aria-level='2']", text: heading
  end

  def assert_no_forbidden_words
    assert_no_match(/\b(work|working|job|jobs|employee|employees|staff)\b/i, main_text)
  end
end
