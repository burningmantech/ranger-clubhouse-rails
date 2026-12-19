# frozen_string_literal: true

require "test_helper"

class VolunteerControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers
  include AuthenticationTestHelper
  include CacheTestHelper

  setup do
    Rails.cache.clear
    Current.reset
    Setting.where(name: Setting::VOLUNTEER_APPLICATION_ENABLED).delete_all
    ActionMailer::Base.deliveries.clear
    clear_enqueued_jobs
  end

  teardown do
    travel_back
    Current.reset
    Rails.cache.clear
    ActionMailer::Base.deliveries.clear
    clear_enqueued_jobs
  end

  def open_application(enabled)
    Setting.find_or_initialize_by(name: Setting::VOLUNTEER_APPLICATION_ENABLED)
           .update!(value: enabled.to_s)
  end

  def on_training_server
    previous = ENV.fetch("RANGER_CLUBHOUSE_GROUNDHOG_DAY_TIME", nil)
    ENV["RANGER_CLUBHOUSE_GROUNDHOG_DAY_TIME"] = "the middle of the burn"
    yield
  ensure
    ENV["RANGER_CLUBHOUSE_GROUNDHOG_DAY_TIME"] = previous
  end

  def answer_through_attended(reason: VolunteerVettingForm::REASON_BECOME_RANGER, over_18: "yes", attended: "yes")
    post volunteer_path(step: "reason"), params: { volunteer_vetting_form: { reason: } }
    post volunteer_path(step: "age"), params: { volunteer_vetting_form: { over_18: } }
    post volunteer_path(step: "attended"), params: { volunteer_vetting_form: { attended: } }
  end

  def complete_vetting(years: ["2024"])
    answer_through_attended
    post volunteer_path(step: "years"), params: { volunteer_vetting_form: { years: ["", *years] } }
  end

  # ----------------------------------------------------------- closed doors

  test "with the setting unset, GET /volunteer shows the closed page as 200 without an error log or step chips" do
    assert_no_difference "ErrorLog.count" do
      get volunteer_path
    end

    assert_response :success
    assert_select "h1", text: "Volunteer Application"
    assert_select "nav[aria-label='Application progress']", false
    assert_match "Applications Are Closed", response.body
    assert_match "not open right now", response.body
    assert_select "a[href=?]", "https://rangers.burningman.org"
  end

  test "with the setting off, POST /volunteer turns around to the closed page" do
    open_application(false)

    post volunteer_path(step: "reason"), params: { volunteer_vetting_form: { reason: "become_ranger" } }

    assert_response :see_other
    assert_redirected_to volunteer_path

    follow_redirect!
    assert_response :success
    assert_match "Applications Are Closed", response.body
  end

  test "on the training server, /volunteer is closed even when the setting is on" do
    open_application(true)

    on_training_server do
      get volunteer_path

      assert_response :success
      assert_match "Applications Are Closed", response.body

      post volunteer_path(step: "reason"), params: { volunteer_vetting_form: { reason: "become_ranger" } }

      assert_response :see_other
      assert_redirected_to volunteer_path
    end
  end

  # ------------------------------------------------------------- start page

  test "during the open cycle, GET /volunteer shows the start page without an off-season notice and links to reason" do
    open_application(true)

    travel_to Time.zone.local(2026, 5, 15, 12, 0, 0) do
      get volunteer_path

      assert_response :success
      assert_select "h1", text: "Volunteer Application"
      assert_select "nav[aria-label='Application progress'] span.badge", count: 3
      assert_select "nav[aria-label='Application progress'] span[aria-current='step']", text: /1\. Check You Qualify/
      assert_select "[role=heading][aria-level='2']", text: /Before You Begin/
      assert_select "h3", text: "What to Expect"
      assert_select "h3", text: "What to Have Ready"
      assert_match(/about 10 minutes/, response.body)
      assert_match(/Four quick questions/, response.body)
      assert_match(/email confirmation/, response.body)
      assert_match(/Five application questions/, response.body)
      assert_match(/Five callsigns/, response.body)
      assert_match(/mailing address/, response.body)
      assert_no_match(/reviewed starting March 1/, response.body)
      assert_select "a.btn-primary", count: 1, text: /Start Application/
      assert_select "a.btn-primary[href=?]", volunteer_path(step: "reason")
    end
  end

  test "outside March 1 to July 1, the start page says when review begins" do
    open_application(true)

    travel_to Time.zone.local(2027, 1, 15, 12, 0, 0) do
      get volunteer_path

      assert_response :success
      assert_match(/reviewed starting March 1, 2027/, response.body)
      assert_select "a.btn-primary[href=?]", volunteer_path(step: "reason")
    end

    travel_to Time.zone.local(2026, 8, 15, 12, 0, 0) do
      get volunteer_path

      assert_response :success
      assert_match(/reviewed starting March 1, 2027/, response.body)
      assert_select "a.btn-primary[href=?]", volunteer_path(step: "cycle_notice")
    end
  end

  test "an unrecognised step starts over at the start page" do
    open_application(true)

    get volunteer_path(step: "wander-off")

    assert_response :success
    assert_match "Before You Begin", response.body
  end

  # ----------------------------------------------------------- cycle notice

  test "cycle notice appears July 2 through Labor Day, advances on yes, and stops on no" do
    open_application(true)

    travel_to Time.zone.local(2026, 8, 15, 12, 0, 0) do
      get volunteer_path(step: "cycle_notice")
      assert_response :success
      assert_select "[role=heading][aria-level='2']", text: /Application Cycle Notice/
      assert_match(/2026 event has ended/, response.body)
      assert_match(/2027 Burning Man event/, response.body)
      assert_select "main .btn-primary", count: 1

      post volunteer_path(step: "cycle_notice"), params: { volunteer_vetting_form: { cycle_continue: "no" } }
      assert_response :see_other
      assert_redirected_to volunteer_path(step: "stop_cycle")

      follow_redirect!
      assert_response :success
      assert_select ".box-info strong", text: /2026 event have closed/
      assert_select "a[href=?]", "https://profiles.burningman.org"
      assert_select "main .btn-primary", count: 1

      post volunteer_path(step: "cycle_notice"), params: { volunteer_vetting_form: { cycle_continue: "yes" } }
      assert_response :see_other
      assert_redirected_to volunteer_path(step: "reason")
      assert_nil session[:volunteer]
    end
  end

  test "cycle notice redirects to reason outside July 2 through Labor Day" do
    open_application(true)

    travel_to Time.zone.local(2026, 9, 8, 12, 0, 0) do
      get volunteer_path(step: "cycle_notice")
      assert_redirected_to volunteer_path(step: "reason")
    end
  end

  # ----------------------------------------------------------- stop paths

  test "training only stops with a link to /register and profiles.burningman.org" do
    open_application(true)

    assert_no_difference "ProspectiveApplication.count" do
      post volunteer_path(step: "reason"),
           params: { volunteer_vetting_form: { reason: VolunteerVettingForm::REASON_TRAINING_ONLY } }
    end

    assert_response :see_other
    assert_redirected_to volunteer_path(step: "stop_training")

    follow_redirect!
    assert_response :success
    assert_select "[role=heading][aria-level='2']", text: /Auditing Ranger Training/
    assert_select ".box-info strong", text: /do not need a Ranger application/
    assert_select "a.btn-primary[href=?]", register_path, count: 1
    assert_select "a[href=?]", "https://profiles.burningman.org"
  end

  test "returning Ranger stops with a link to sign in and profiles.burningman.org" do
    open_application(true)

    assert_no_difference "ProspectiveApplication.count" do
      post volunteer_path(step: "reason"),
           params: { volunteer_vetting_form: { reason: VolunteerVettingForm::REASON_RETURNING_RANGER } }
    end

    assert_response :see_other
    assert_redirected_to volunteer_path(step: "stop_returning")

    follow_redirect!
    assert_response :success
    assert_select "[role=heading][aria-level='2']", text: /Returning Black Rock Rangers/
    assert_select ".box-info strong", text: /You do not need to reapply\./
    assert_select "a.btn-primary[href=?]", root_path, count: 1
    assert_select "a[href=?]", "https://profiles.burningman.org"
  end

  test "under 18 stops with an age requirement message and profiles.burningman.org" do
    open_application(true)

    post volunteer_path(step: "reason"),
         params: { volunteer_vetting_form: { reason: VolunteerVettingForm::REASON_BECOME_RANGER } }
    post volunteer_path(step: "age"), params: { volunteer_vetting_form: { over_18: "no" } }

    assert_response :see_other
    assert_redirected_to volunteer_path(step: "stop_age")

    follow_redirect!
    assert_response :success
    assert_select "[role=heading][aria-level='2']", text: /Minimum Age Requirement/
    assert_select ".box-info strong", text: /must be 18 or older/
    assert_select "main .btn-primary", count: 1
    assert_select "a[href=?]", "https://profiles.burningman.org"
  end

  test "not attended in the qualifying range stops with encouragement and profiles.burningman.org" do
    open_application(true)

    travel_to Time.zone.local(2026, 8, 15, 12, 0, 0) do
      answer_through_attended(attended: "never")
      assert_redirected_to volunteer_path(step: "stop_attended")
      get volunteer_path(step: "attended")
      assert_select "label", text: "No, I have never attended Burning Man."

      answer_through_attended(attended: "no")

      assert_response :see_other
      assert_redirected_to volunteer_path(step: "stop_attended")

      follow_redirect!
      assert_response :success
      assert_select "[role=heading][aria-level='2']", text: /Burning Man Attendance Requirement/
      assert_select ".box-warning strong", text: /2017 to 2025/
      assert_match(/apply after you attend Burning Man/, response.body)
      assert_select "main .btn-primary", count: 1
      assert_select "a[href=?]", "https://profiles.burningman.org"
    end
  end

  # --------------------------------------------- attended range and years

  test "attended question shows 2017 to 2025 in August 2026, excludes Regionals, and notes 2020 and 2021" do
    open_application(true)

    travel_to Time.zone.local(2026, 8, 15, 12, 0, 0) do
      post volunteer_path(step: "reason"),
           params: { volunteer_vetting_form: { reason: VolunteerVettingForm::REASON_BECOME_RANGER } }
      post volunteer_path(step: "age"), params: { volunteer_vetting_form: { over_18: "yes" } }

      get volunteer_path(step: "attended")
      assert_response :success
      assert_select "[role=heading][aria-level='2']", text: /Burning Man Attendance/
      assert_match(/2017 to 2025/, response.body)
      assert_match(/Regional Burns/, response.body)
      assert_match(/2020 and 2021 were not official Burning Man events/, response.body)
      assert_select "main .btn-primary", count: 1
    end
  end

  test "attended question omits 2020 and 2021 note once the range moves past them" do
    open_application(true)

    travel_to Time.zone.local(2032, 5, 15, 12, 0, 0) do
      post volunteer_path(step: "reason"),
           params: { volunteer_vetting_form: { reason: VolunteerVettingForm::REASON_BECOME_RANGER } }
      post volunteer_path(step: "age"), params: { volunteer_vetting_form: { over_18: "yes" } }

      get volunteer_path(step: "attended")
      assert_response :success
      assert_match(/2022 to 2031/, response.body)
      assert_no_match(/2020 and 2021/, response.body)
    end
  end

  test "years page offers 1986 through last year on Labor Day and adds this year the day after" do
    open_application(true)

    travel_to Time.zone.local(2026, 9, 7, 12, 0, 0) do
      answer_through_attended
      get volunteer_path(step: "years")

      assert_response :success
      assert_select "[role=heading][aria-level='2']", text: /Years Attended/
      assert_select "input[type=checkbox][value='2025']"
      assert_select "input[type=checkbox][value='1986']"
      assert_select "input[type=checkbox][value='2026']", false
      assert_select "input[type=checkbox][value='2020']:not([disabled])"
      assert_select "input[type=checkbox][value='2021']:not([disabled])"
      assert_includes main_text, "You may select 2020 and 2021, but they do not count toward this requirement."
      # Every year is on the page at once, in columns: none sits in a disclosure.
      assert_select "details input[type=checkbox]", false
      assert_select "main input[type=checkbox][name='volunteer_vetting_form[years][]']", count: 40
      assert_select "main .btn-primary", count: 1

      # Posting 2026 before the day after Labor Day is refused.
      post volunteer_path(step: "years"), params: { volunteer_vetting_form: { years: ["2026"] } }
      assert_response :unprocessable_entity
    end

    travel_to Time.zone.local(2026, 9, 8, 12, 0, 0) do
      answer_through_attended
      get volunteer_path(step: "years")

      assert_response :success
      assert_select "input[type=checkbox][value='2026']"
      assert_select "input[type=checkbox][value='1986']"

      post volunteer_path(step: "years"), params: { volunteer_vetting_form: { years: ["2026"] } }
      assert_response :see_other
      assert_redirected_to volunteer_path(step: "email")
    end
  end

  test "2020 and 2021 are kept when posted with a qualifying year, and refused on their own" do
    open_application(true)

    travel_to Time.zone.local(2026, 8, 15, 12, 0, 0) do
      answer_through_attended

      post volunteer_path(step: "years"), params: { volunteer_vetting_form: { years: %w[2020 2021] } }
      assert_response :unprocessable_entity
      assert_select "[role=alert]", text: /2017 to 2025/
      assert_nil session[:volunteer]["years"]

      post volunteer_path(step: "years"), params: { volunteer_vetting_form: { years: %w[2020 2025] } }
      assert_redirected_to volunteer_path(step: "email")
      assert_equal [2020, 2025], session[:volunteer]["years"]
    end
  end

  test "submitting no qualifying year shows an inline message naming the range and offering No" do
    open_application(true)

    travel_to Time.zone.local(2026, 8, 15, 12, 0, 0) do
      answer_through_attended

      post volunteer_path(step: "years"), params: { volunteer_vetting_form: { years: ["", "2015"] } }

      assert_response :unprocessable_entity
      assert_select "[role=alert]", text: /2017 to 2025/
      assert_select "a[href=?]", volunteer_path(step: "stop_attended"), text: /No/
      assert_select "input[type=checkbox][value='2015'][checked]"
    end
  end

  # ------------------------------------------ success path, session, back

  test "full qualifying flow reaches the email placeholder, stores only the four answers, and walks back" do
    open_application(true)

    travel_to Time.zone.local(2026, 8, 15, 12, 0, 0) do
      assert_no_difference "ProspectiveApplication.count" do
        post volunteer_path(step: "cycle_notice"), params: { volunteer_vetting_form: { cycle_continue: "yes" } }
        assert_redirected_to volunteer_path(step: "reason")

        post volunteer_path(step: "reason"),
             params: { volunteer_vetting_form: { reason: VolunteerVettingForm::REASON_BECOME_RANGER } }
        assert_redirected_to volunteer_path(step: "age")

        post volunteer_path(step: "age"), params: { volunteer_vetting_form: { over_18: "yes" } }
        assert_redirected_to volunteer_path(step: "attended")

        post volunteer_path(step: "attended"), params: { volunteer_vetting_form: { attended: "yes" } }
        assert_redirected_to volunteer_path(step: "years")

        post volunteer_path(step: "years"), params: { volunteer_vetting_form: { years: ["", "2024", "2015"] } }
        assert_response :see_other
        assert_redirected_to volunteer_path(step: "email")
      end

      assert_equal(
        {
          "reason" => "become_ranger",
          "over_18" => "yes",
          "attended" => "yes",
          "years" => [2015, 2024]
        },
        session[:volunteer]
      )

      follow_redirect!
      assert_response :success
      assert_select "[role=heading][aria-level='2']", text: /Confirm Your Email/
      assert_select "nav[aria-label='Application progress'] span[aria-current='step']", text: /2\. Confirm Email/
      assert_select "nav[aria-label='Application progress'] i.fa-check", count: 1

      # Walking back restores the previously chosen answers on each step.
      get volunteer_path(step: "years")
      assert_response :success
      assert_select "input[type=checkbox][value='2024'][checked]"
      assert_select "input[type=checkbox][value='2015'][checked]"

      get volunteer_path(step: "attended")
      assert_response :success
      assert_select "input[type=radio][value='yes'][checked]"

      get volunteer_path(step: "age")
      assert_response :success
      assert_select "input[type=radio][value='yes'][checked]"

      get volunteer_path(step: "reason")
      assert_response :success
      assert_select "input[type=radio][value='become_ranger'][checked]"
    end
  end

  test "visiting email without complete qualifying answers returns to the first unanswered step" do
    open_application(true)

    get volunteer_path(step: "email")
    assert_redirected_to volunteer_path(step: "reason")

    post volunteer_path(step: "reason"),
         params: { volunteer_vetting_form: { reason: VolunteerVettingForm::REASON_BECOME_RANGER } }
    get volunteer_path(step: "email")
    assert_redirected_to volunteer_path(step: "age")

    post volunteer_path(step: "age"), params: { volunteer_vetting_form: { over_18: "yes" } }
    get volunteer_path(step: "email")
    assert_redirected_to volunteer_path(step: "attended")

    post volunteer_path(step: "attended"), params: { volunteer_vetting_form: { attended: "yes" } }
    get volunteer_path(step: "email")
    assert_redirected_to volunteer_path(step: "years")
  end

  test "blank radio submission returns 422 and malformed params return 400" do
    open_application(true)

    post volunteer_path(step: "reason"), params: { volunteer_vetting_form: { reason: "" } }
    assert_response :unprocessable_entity
    assert_select "[role=alert]", text: /Choose why you are applying\./

    post volunteer_path(step: "reason"), params: { volunteer_vetting_form: "not-a-form" }
    assert_response :bad_request
  end

  test "vetting pages never auto-advance on radio or checkbox clicks and have Title Case headings" do
    open_application(true)

    travel_to Time.zone.local(2026, 8, 15, 12, 0, 0) do
      answer_through_attended

      %w[cycle_notice reason age attended years].each do |step|
        get volunteer_path(step:)
        assert_response :success
        assert_select "main .btn-primary", count: 1
        assert_select "input[data-action*='submit']", false
        assert_select "[role=heading][aria-level='2']" do |headings|
          headings.each { |heading| assert_no_match(/\?\z/, heading.text.strip) }
        end
      end
    end
  end

  # ------------------------------------------------------------ rate limit

  test "30 vetting posts in a minute are allowed and the 31st is refused" do
    open_application(true)

    with_cache_store do
      30.times do |attempt|
        post volunteer_path(step: "reason"),
             params: { volunteer_vetting_form: { reason: VolunteerVettingForm::REASON_BECOME_RANGER } }
        assert_response :see_other, "expected post #{attempt + 1} to be allowed"
        assert_redirected_to volunteer_path(step: "age"), "expected post #{attempt + 1} to advance"
        assert_nil flash[:error]
      end

      post volunteer_path(step: "reason"),
           params: { volunteer_vetting_form: { reason: VolunteerVettingForm::REASON_TRAINING_ONLY } }
      assert_response :see_other
      assert_redirected_to volunteer_path(step: "reason")
      assert_equal "Too many attempts. Please try again in a minute.", flash[:error]
      assert_equal VolunteerVettingForm::REASON_BECOME_RANGER, session[:volunteer]["reason"]
    end
  end

  # -------------------------------------------------- privacy and sign-in

  test "responses are not stored, not indexed, and send no referrer" do
    get volunteer_path

    assert_equal "no-store", response.headers["Cache-Control"]
    assert_equal "no-referrer", response.headers["Referrer-Policy"]
    assert_equal "noindex", response.headers["X-Robots-Tag"]
    assert_select "meta[name=robots][content='noindex,nofollow']"

    open_application(true)
    get volunteer_path

    assert_equal "no-store", response.headers["Cache-Control"]
    assert_equal "no-referrer", response.headers["Referrer-Policy"]
    assert_equal "noindex", response.headers["X-Robots-Tag"]
  end

  test "a signed-in past prospective sees the page with no signed-in navigation" do
    open_application(true)
    past_prospective = person(:past_prospective_ranger)
    sign_in_as(past_prospective)

    get volunteer_path

    assert_response :success
    assert_match "Before You Begin", response.body
    assert_nil Current.person
    assert_select "#sidebar-toggle", false
    assert_select "#menu-open", false
    assert_select ".account-menu", false
    assert_select "turbo-cable-stream-source", false
    assert_no_match(/#{past_prospective.callsign}/, response.body)
  end

  test "a signed-in active Ranger also sees no signed-in navigation" do
    open_application(true)
    ranger = person(:active_ranger)
    sign_in_as(ranger)

    get volunteer_path

    assert_response :success
    assert_nil Current.person
    assert_select "#sidebar-toggle", false
    assert_select ".account-menu", false
    assert_no_match(/#{ranger.callsign}/, response.body)
  end

  # ------------------------------------------ Part 2: email & confirmation

  test "email step validates sendable address and human sum, keeping typed values on 422" do
    open_application(true)

    travel_to Time.zone.local(2026, 5, 15, 12, 0, 0) do
      complete_vetting

      get volunteer_path(step: "email")
      assert_response :success
      assert_select "[role=heading][aria-level='2']", text: /Confirm Your Email/
      assert_select "label", text: /#{Regexp.escape(RegisterForm::HUMAN_QUESTION)}/
      assert_select "main .btn-primary", count: 1

      post volunteer_path(step: "email"),
           params: { volunteer_email_form: { email: "name@gmailcom", human_answer: "99" } }

      assert_response :unprocessable_entity
      assert_select "[role=alert]", text: /Email address must be a full address that mail can reach, like name@example\.com\./
      assert_select "[role=alert]", text: /Enter the number\./
      assert_select "input[name='volunteer_email_form[email]'][value='name@gmailcom']"
      assert_select "input[name='volunteer_email_form[human_answer]'][value='99']"
      assert_equal 0, ProspectiveApplication.where(email: "name@gmailcom").count
    end
  end

  test "full Part 2 happy path creates row, logs send, emails verification, confirms via POST, and lands on /volunteer/:uuid" do
    open_application(true)
    ActionLog.delete_all

    travel_to Time.zone.local(2026, 8, 15, 14, 30, 0) do
      complete_vetting(years: ["2024", "2015"])

      # Step 1: submit email (mixed case and surrounding spaces) and sum.
      assert_no_difference "ProspectiveApplication.count" do
        post volunteer_path(step: "email"),
             params: { volunteer_email_form: { email: "  Fresh.Stranger@Example.COM ",
                                               human_answer: RegisterForm::HUMAN_ANSWER.to_s } }
      end
      assert_response :see_other
      assert_redirected_to volunteer_path(step: "email_confirm")

      # Step 2: "Is this right?" shows the normalized address back, with Change Email Address link.
      follow_redirect!
      assert_response :success
      assert_select "[role=heading][aria-level='2']", text: /Check Your Email Address/
      assert_match "Is this email address right?", response.body
      assert_match "fresh.stranger@example.com", response.body
      assert_select "main .btn-primary", count: 1
      assert_select "a[href=?]", volunteer_path(step: "email"), text: /Change Email Address/

      # Going back to Change Email Address keeps the typed email pre-filled.
      get volunteer_path(step: "email")
      assert_response :success
      assert_select "input[name='volunteer_email_form[email]'][value='fresh.stranger@example.com']"

      # Step 3: confirm "Is this right?" -> creates row, log row, anonymous ActionLog, enqueues verification email.
      assert_difference ["ProspectiveApplication.count", "ProspectiveApplicationLog.count"], 1 do
        assert_enqueued_emails 1 do
          post volunteer_path(step: "email_confirm")
        end
      end

      application = ProspectiveApplication.find_by!(email: "fresh.stranger@example.com")
      assert_equal ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY, application.status
      assert_equal 2027, application.year
      assert_equal "2015;2024", application.events_attended
      assert application.is_over_18
      assert_equal ProspectiveApplication::EXPERIENCE_BRC2, application.experience
      assert_nil application.bpguid
      assert_not_nil application.uuid
      assert_in_delta Time.zone.now, application.email_verification_sent_at, 2.seconds

      log = application.audit_logs.sole
      assert_equal ProspectiveApplicationLog::ACTION_EMAIL_VERIFICATION_SENT, log.action
      assert_equal({ "email" => "fresh.stranger@example.com" }, log.data)
      assert_nil log.person_id

      audit = ActionLog.where(event: "prospective-application-create").last
      assert_not_nil audit
      assert_nil audit.person_id
      assert_no_match application.uuid, audit.data.to_json

      # UUID must not appear in the redirect or headers before confirmation.
      assert_response :see_other
      assert_redirected_to volunteer_path(step: "check_inbox")
      assert_no_match application.uuid, response.headers.to_s
      assert_no_match application.uuid, response.body

      # Step 4: "Check Your Inbox" names sender, subject, mentions spam, says tab can be closed, no UUID.
      follow_redirect!
      assert_response :success
      assert_select "[role=heading][aria-level='2']", text: /Check Your Inbox/
      assert_match "fresh.stranger@example.com", response.body
      assert_match "Ranger Volunteer Coordinators", response.body
      assert_match EmailAddresses::VOLUNTEER_COORDINATORS_TEAM, response.body
      assert_match ProspectiveApplication::EmailVerificationMailer::DEFAULT_SUBJECT, response.body
      assert_match(/spam/i, response.body)
      assert_match(/close this tab/i, response.body)
      assert_no_match application.uuid, response.body
      assert_no_match application.uuid, response.headers.to_s

      # Deliver the verification email and inspect it + its withheld MailLog row.
      perform_enqueued_jobs
      verify_mail = ActionMailer::Base.deliveries.last
      assert_equal ["fresh.stranger@example.com"], verify_mail.to
      assert_no_match application.uuid, verify_mail.html_part.body.to_s
      assert_no_match application.uuid, verify_mail.text_part.body.to_s

      verify_mail_log = MailLog.find_by!(message_id: verify_mail.message_id)
      assert_equal application.id, verify_mail_log.prospective_application_id
      assert verify_mail_log.body_withheld?
      assert_nil MailLog.where(id: verify_mail_log.id).pick(:body)

      confirm_path = verify_mail.text_part.body.to_s[%r{/volunteer/confirm/\S+}]
      assert_not_nil confirm_path

      # Step 5: GET confirm link changes NOTHING and leaks NO UUID.
      assert_no_difference ["ProspectiveApplicationLog.count", "ActionMailer::Base.deliveries.size"] do
        assert_no_enqueued_emails do
          get confirm_path
        end
      end
      assert_response :success
      assert_equal ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY, application.reload.status
      assert_select "[role=heading][aria-level='2']", text: /Confirm Your Email/
      assert_select "form[action=?][method=post]", confirm_path
      assert_select "main .btn-primary", count: 1
      assert_select "main input.btn-primary[value='Confirm My Email Address']", count: 1
      assert_no_match application.uuid, response.body
      assert_no_match application.uuid, response.headers.to_s

      # Step 6: POST confirm button confirms, logs link send, enqueues application-link email once, redirects to /volunteer/:uuid.
      assert_enqueued_emails 1 do
        post confirm_path
      end

      assert_response :see_other
      assert_redirected_to volunteer_application_path(id: application.uuid)
      assert_equal ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION, application.reload.status

      link_log = application.audit_logs.find_by!(action: ProspectiveApplicationLog::ACTION_APPLICATION_LINK_SENT)
      assert_equal({ "email" => "fresh.stranger@example.com" }, link_log.data)
      assert_nil link_log.person_id

      # Deliver the application-link email and verify it carries /volunteer/:uuid and keeps its body in MailLog.
      perform_enqueued_jobs
      link_mail = ActionMailer::Base.deliveries.last
      assert_equal ["fresh.stranger@example.com"], link_mail.to
      assert_includes link_mail.html_part.body.to_s, "/volunteer/#{application.uuid}"
      assert_includes link_mail.text_part.body.to_s, "/volunteer/#{application.uuid}"

      link_mail_log = MailLog.find_by!(message_id: link_mail.message_id)
      assert_equal application.id, link_mail_log.prospective_application_id
      assert_not link_mail_log.body_withheld?
      assert_includes link_mail_log.body, "/volunteer/#{application.uuid}"

      # Step 7: /volunteer/:uuid opens Question 1 of 5 for complete-application.
      follow_redirect!
      assert_response :success
      assert_select "nav[aria-label='Application progress'] span[aria-current='step']", text: /3\. Your Application/
      assert_select "nav[aria-label='Application progress'] i.fa-check", count: 2
      assert_select "[role=heading][aria-level='2']", text: /Why Become a Ranger/
      assert_match(/Question 1 of 5/, main_text)
      assert_match(/Each answer is saved when you continue\. The link in your email brings you back here\./, main_text)

      # Reusing the confirm link now shows the expired page and sends no second email.
      get confirm_path
      assert_response :success
      assert_select "[role=heading][aria-level='2']", text: /Confirmation Link Expired/
      assert_select "a.btn-primary[href=?]", volunteer_path, text: /Start Again/

      assert_no_enqueued_emails do
        post confirm_path
      end
      assert_response :unprocessable_entity
      assert_select "[data-controller=scroll-to-top]"
      assert_select "a.btn-primary[href=?]", volunteer_path, text: /Start Again/
    end
  end

  test "single attended year derives experience brc1" do
    open_application(true)

    travel_to Time.zone.local(2026, 5, 15, 12, 0, 0) do
      complete_vetting(years: ["2024"])
      post volunteer_path(step: "email"),
           params: { volunteer_email_form: { email: "one.year@example.com",
                                             human_answer: RegisterForm::HUMAN_ANSWER.to_s } }
      post volunteer_path(step: "email_confirm")

      application = ProspectiveApplication.find_by!(email: "one.year@example.com")
      assert_equal "2024", application.events_attended
      assert_equal ProspectiveApplication::EXPERIENCE_BRC1, application.experience
    end
  end

  test "expired and altered confirmation tokens show a page that offers to start again" do
    open_application(true)

    application = ProspectiveApplication.create!(
      email: "expire.me@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY
    )
    token = application.email_verification_token

    # Altered token
    get volunteer_confirm_path(id: "#{token}tampered")
    assert_response :success
    assert_select "[role=heading][aria-level='2']", text: /Confirmation Link Expired/
    assert_select "a.btn-primary[href=?]", volunteer_path, text: /Start Again/

    assert_no_enqueued_emails do
      post volunteer_confirm_path(id: "#{token}tampered")
    end
    assert_response :unprocessable_entity
    assert_equal ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY, application.reload.status

    # Expired token (after 7 days)
    travel 7.days + 1.minute do
      get volunteer_confirm_path(id: token)
      assert_response :success
      assert_select "[role=heading][aria-level='2']", text: /Confirmation Link Expired/
      assert_select "a.btn-primary[href=?]", volunteer_path, text: /Start Again/

      assert_no_enqueued_emails do
        post volunteer_confirm_path(id: token)
      end
      assert_response :unprocessable_entity
      assert_equal ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY, application.reload.status
    end
  end

  test "GET /volunteer/:uuid shows plain-word status for non-complete-application rows, nothing editable, and 404 for unknown UUID" do
    open_application(true)

    pending_app = ProspectiveApplication.create!(
      email: "pending.view@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_PENDING,
      assigned_person: person(:active_ranger)
    )
    ProspectiveApplicationNote.create!(
      prospective_application: pending_app,
      person: person(:active_ranger),
      type: ProspectiveApplicationNote::TYPE_VC_COMMENT,
      note: "Secret VC comment"
    )

    get volunteer_application_path(id: pending_app.uuid)
    assert_response :success
    assert_select "[role=heading][aria-level='2']", text: /Application Received/
    assert_match(/Volunteer Coordinators will be in touch by email/i, response.body)
    assert_select "main form", false
    assert_no_match(/Secret VC comment/, response.body)
    assert_no_match(/#{pending_app.assigned_person.callsign}/, response.body)

    bonked_app = ProspectiveApplication.create!(
      email: "bonked.view@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_REJECT_PRE_BONK
    )
    get volunteer_application_path(id: bonked_app.uuid)
    assert_response :success
    assert_match(/on file/i, response.body)
    assert_no_match(/bonk|reject/i, response.body)

    # Unknown UUID returns 404 without writing to ErrorLog.
    assert_no_difference "ErrorLog.count" do
      get volunteer_application_path(id: SecureRandom.uuid_v7)
    end
    assert_response :not_found
    assert_select "[role=heading][aria-level='2']", text: /Application Not Found/

    # Non-UUID segment does not match the route.
    get "/volunteer/not-a-uuid"
    assert_response :not_found
  end

  test "visiting check_inbox or email_confirm without session state redirects cleanly" do
    open_application(true)

    get volunteer_path(step: "check_inbox")
    assert_redirected_to volunteer_path

    get volunteer_path(step: "email_confirm")
    assert_redirected_to volunteer_path(step: "reason")

    post volunteer_path(step: "email_confirm")
    assert_response :see_other
    assert_redirected_to volunteer_path(step: "reason")
  end

  test "a signed-in VC confirming an applicant's link is never recorded as the author" do
    open_application(true)
    vc = person(:active_ranger)
    sign_in_as(vc)

    application = ProspectiveApplication.create!(
      email: "vc.browser@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY
    )
    token = application.email_verification_token

    post volunteer_confirm_path(id: token)
    assert_response :see_other
    assert_redirected_to volunteer_application_path(id: application.uuid)

    application.reload
    assert_nil application.updated_by_person_id
    link_log = application.audit_logs.find_by!(action: ProspectiveApplicationLog::ACTION_APPLICATION_LINK_SENT)
    assert_nil link_log.person_id
    audit = ActionLog.where(event: "prospective-application-update").order(:id).last
    assert_nil audit.person_id
  end

  test "kill switch closes confirm and application routes too" do
    open_application(false)
    application = ProspectiveApplication.create!(
      email: "closed.check@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY
    )
    token = application.email_verification_token

    get volunteer_confirm_path(id: token)
    assert_response :success
    assert_match "Applications Are Closed", response.body

    post volunteer_confirm_path(id: token)
    assert_response :see_other
    assert_redirected_to volunteer_path
    assert_equal ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY, application.reload.status

    get volunteer_application_path(id: application.uuid)
    assert_response :success
    assert_match "Applications Are Closed", response.body
  end

  # ---------------------------------------------------- Part 2 rate limits

  test "email step allows 5 posts in a minute, refuses the 6th, and keeps its own counter from vetting" do
    open_application(true)

    with_cache_store do
      travel_to Time.zone.local(2026, 5, 15, 12, 0, 0) do
        complete_vetting

        5.times do |attempt|
          post volunteer_path(step: "email"),
               params: { volunteer_email_form: { email: "attempt#{attempt}@example.com",
                                                 human_answer: RegisterForm::HUMAN_ANSWER.to_s } }
          assert_response :see_other, "expected email post #{attempt + 1} to be allowed"
          assert_redirected_to volunteer_path(step: "email_confirm")
          assert_nil flash[:error]
        end

        post volunteer_path(step: "email"),
             params: { volunteer_email_form: { email: "attempt6@example.com",
                                               human_answer: RegisterForm::HUMAN_ANSWER.to_s } }
        assert_response :see_other
        assert_redirected_to volunteer_path(step: "email")
        assert_equal "Too many attempts. Please try again in a minute.", flash[:error]

        # Vetting counter is separate, so posting a vetting step still succeeds.
        post volunteer_path(step: "reason"),
             params: { volunteer_vetting_form: { reason: VolunteerVettingForm::REASON_BECOME_RANGER } }
        assert_response :see_other
        assert_redirected_to volunteer_path(step: "age")
      end
    end
  end

  test "confirm route allows 30 requests in a minute and answers 429 on the 31st" do
    open_application(true)

    with_cache_store do
      30.times do |attempt|
        get volunteer_confirm_path(id: "not-a-valid-token")
        assert_response :success, "expected confirm request #{attempt + 1} to be allowed"
      end

      get volunteer_confirm_path(id: "not-a-valid-token")
      assert_response :too_many_requests
      assert_match "Too Many Attempts", response.body
    end
  end

  test "application route allows 30 requests in a minute and answers 429 on the 31st" do
    open_application(true)
    application = ProspectiveApplication.create!(
      email: "rate.app@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION
    )

    with_cache_store do
      30.times do |attempt|
        get volunteer_application_path(id: application.uuid)
        assert_response :success, "expected application request #{attempt + 1} to be allowed"
      end

      get volunteer_application_path(id: application.uuid)
      assert_response :too_many_requests
      assert_match "Too Many Attempts", response.body
    end
  end

  # ------------------------------------------ Part 2: known addresses

  def submit_email(email)
    post volunteer_path(step: "email"),
         params: { volunteer_email_form: { email:, human_answer: RegisterForm::HUMAN_ANSWER.to_s } }
  end

  def main_text
    Nokogiri::HTML5.parse(response.body).at_css("main").text
  end

  def assert_no_status_or_forbidden_words(text)
    assert_no_match(
      /\b(active|inactive|retired|prospective|alpha|auditor|echelon|bonked|pre-bonk|uberbonked|suspended|dismissed|resigned|deceased|pending|queued|duplicate|rejected|email-verify|work|working|job)\b/i,
      text
    )
  end

  test "active Ranger statuses are told they are already a Ranger to sign in, leaking nothing, with no row created" do
    open_application(true)

    # Active, inactive, retired fixtures plus an inactive extension account.
    inactive_ext = person(:inactive_ranger).dup
    inactive_ext.assign_attributes(
      callsign: "ExtRanger",
      callsign_normalized: "extranger",
      email: "ext.ranger@example.com",
      status: Person::INACTIVE_EXTENSION
    )
    inactive_ext.save!

    # Even if an application row exists this year, the active account branch wins.
    ProspectiveApplication.create!(
      email: person(:active_ranger).email,
      year: 2026,
      status: ProspectiveApplication::STATUS_PENDING
    )

    travel_to Time.zone.local(2026, 5, 15, 12, 0, 0) do
      [person(:active_ranger), person(:inactive_ranger), person(:retired_ranger), inactive_ext].each do |ranger|
        complete_vetting

        assert_no_difference "ProspectiveApplication.count" do
          assert_no_enqueued_emails do
            submit_email("  #{ranger.email.upcase} ")
          end
        end

        assert_response :see_other
        assert_redirected_to volunteer_path(step: "email_ranger")

        follow_redirect!
        assert_response :success
        assert_select "[role=heading][aria-level='2']", text: /Existing Ranger Account/
        assert_select ".box-info strong", text: /already a Black Rock Ranger/
        assert_select "a.btn-primary[href=?]", root_path, count: 1
        assert_select "main .btn-primary", count: 1
        assert_no_match(/#{Regexp.escape(ranger.callsign)}/i, main_text)
        assert_no_status_or_forbidden_words(main_text)
      end
    end
  end

  test "prospective and alpha accounts are told they are already an applicant to sign in, with no row created" do
    open_application(true)

    travel_to Time.zone.local(2026, 5, 15, 12, 0, 0) do
      [person(:prospective_ranger), person(:alpha_ranger)].each do |applicant|
        complete_vetting

        assert_no_difference "ProspectiveApplication.count" do
          assert_no_enqueued_emails do
            submit_email(applicant.email)
          end
        end

        assert_response :see_other
        assert_redirected_to volunteer_path(step: "email_applicant")

        follow_redirect!
        assert_response :success
        assert_select "[role=heading][aria-level='2']", text: /Existing Applicant Account/
        assert_select ".box-info strong", text: /already a Black Rock Ranger applicant/
        assert_select "a.btn-primary[href=?]", root_path, count: 1
        assert_select "main .btn-primary", count: 1
        assert_no_match(/#{Regexp.escape(applicant.callsign)}/i, main_text)
        assert_no_status_or_forbidden_words(main_text)
      end
    end
  end

  test "past prospective, auditor, and echelon accounts are asked first and can continue, carrying BPGUID when present" do
    open_application(true)

    past = person(:past_prospective_ranger)
    past.update!(bpguid: "PAST-BPGUID-7777")
    auditor = person(:auditor_ranger)
    auditor.update!(bpguid: "AUDITOR-BPGUID-8888")
    echelon = person(:echelon_ranger)
    echelon.update!(bpguid: nil)

    travel_to Time.zone.local(2026, 5, 15, 12, 0, 0) do
      [
        [past, "PAST-BPGUID-7777"],
        [auditor, "AUDITOR-BPGUID-8888"],
        [echelon, nil]
      ].each do |account, expected_bpguid|
        complete_vetting(years: ["2024"])

        assert_no_difference "ProspectiveApplication.count" do
          assert_no_enqueued_emails do
            submit_email(account.email)
          end
        end

        assert_response :see_other
        assert_redirected_to volunteer_path(step: "email_account_continue")

        follow_redirect!
        assert_response :success
        assert_select "[role=heading][aria-level='2']", text: /Existing Clubhouse Account/
        assert_select ".box-info strong", text: /account already exists/
        assert_match(/submit a 2026 Black Rock Ranger application\?/, main_text)
        assert_select "main .btn-primary", count: 1
        assert_no_match(/#{Regexp.escape(account.callsign)}/i, main_text)
        assert_no_match(/#{Regexp.escape(expected_bpguid)}/i, main_text) if expected_bpguid
        assert_no_status_or_forbidden_words(main_text)

        # Cannot skip the question directly to email_confirm.
        get volunteer_path(step: "email_confirm")
        assert_redirected_to volunteer_path(step: "email_account_continue")

        assert_no_difference "ProspectiveApplication.count" do
          post volunteer_path(step: "email_confirm")
        end
        assert_response :see_other
        assert_redirected_to volunteer_path(step: "email_account_continue")

        # Answering yes advances to "Is this right?" without creating a row yet.
        assert_no_difference "ProspectiveApplication.count" do
          post volunteer_path(step: "email_account_continue")
        end
        assert_response :see_other
        assert_redirected_to volunteer_path(step: "email_confirm")

        follow_redirect!
        assert_response :success
        assert_match "Is this email address right?", response.body
        assert_match account.email, response.body

        # Confirming creates the row carrying only the account's BPGUID (when present).
        assert_difference "ProspectiveApplication.count", 1 do
          assert_enqueued_emails 1 do
            post volunteer_path(step: "email_confirm")
          end
        end
        assert_response :see_other
        assert_redirected_to volunteer_path(step: "check_inbox")

        created = ProspectiveApplication.where(email: account.email, year: 2026).last
        assert_equal ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY, created.status
        if expected_bpguid
          assert_equal expected_bpguid, created.bpguid
        else
          assert_nil created.bpguid
        end
        assert_nil created.person_id
        assert_equal "", created.first_name
        assert_equal "", created.last_name
      end
    end
  end

  test "continuing account with an existing application in this intake year is handled by that application" do
    open_application(true)
    past = person(:past_prospective_ranger)
    existing = ProspectiveApplication.create!(
      email: past.email,
      year: 2026,
      status: ProspectiveApplication::STATUS_PENDING
    )

    travel_to Time.zone.local(2026, 5, 15, 12, 0, 0) do
      complete_vetting

      assert_no_difference "ProspectiveApplication.count" do
        assert_enqueued_emails 1 do
          submit_email(past.email)
        end
      end

      assert_response :see_other
      assert_redirected_to volunteer_path(step: "email_link_sent")
      assert_equal 1, existing.audit_logs.where(action: ProspectiveApplicationLog::ACTION_APPLICATION_LINK_SENT).count
    end
  end

  test "other account statuses tell the reader an account exists with sign-in and VC email, leaking no status" do
    open_application(true)

    suspended = person(:bonked_ranger).dup
    suspended.assign_attributes(
      callsign: "SuspendedTest",
      callsign_normalized: "suspendedtest",
      email: "suspended@example.com",
      status: Person::SUSPENDED
    )
    suspended.save!

    uberbonked = person(:bonked_ranger).dup
    uberbonked.assign_attributes(
      callsign: "UberbonkedTest",
      callsign_normalized: "uberbonkedtest",
      email: "uberbonked@example.com",
      status: Person::UBERBONKED
    )
    uberbonked.save!

    travel_to Time.zone.local(2026, 5, 15, 12, 0, 0) do
      [person(:bonked_ranger), person(:deceased_ranger), suspended, uberbonked].each do |account|
        complete_vetting

        assert_no_difference "ProspectiveApplication.count" do
          assert_no_enqueued_emails do
            submit_email(account.email)
          end
        end

        assert_response :see_other
        assert_redirected_to volunteer_path(step: "email_account_exists")

        follow_redirect!
        assert_response :success
        assert_select "[role=heading][aria-level='2']", text: /Existing Clubhouse Account/
        assert_select ".box-info strong", text: /account already exists/
        assert_select "a.btn-primary[href=?]", root_path, count: 1
        assert_select "main a[href=?]", "mailto:#{EmailAddresses::VOLUNTEER_COORDINATORS_TEAM}"
        assert_no_match(/#{Regexp.escape(account.callsign)}/i, main_text)
        assert_no_status_or_forbidden_words(main_text)
      end
    end
  end

  test "email-verify application shows waiting page, refuses resend inside the hour naming the time, and resends after" do
    open_application(true)

    sent_at = Time.zone.local(2026, 5, 15, 12, 0, 0)
    application = ProspectiveApplication.create!(
      email: "waiting.verify@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY,
      email_verification_sent_at: sent_at,
      why_volunteer: "Secret essay answer that must never appear"
    )

    # Inside the hour: no resend button, page names the available time via DateTimeHelper.
    travel_to Time.zone.local(2026, 5, 15, 12, 30, 0) do
      complete_vetting

      assert_no_difference "ProspectiveApplication.count" do
        assert_no_enqueued_emails do
          submit_email("waiting.verify@example.com")
        end
      end

      assert_response :see_other
      assert_redirected_to volunteer_path(step: "email_verify_waiting")

      follow_redirect!
      assert_response :success
      assert_select "[role=heading][aria-level='2']", text: /Waiting for Email Confirmation/
      assert_select ".box-info strong", text: /still waiting/
      assert_match(/spam/i, main_text)
      assert_match "Fri May 15 @ 13:00", main_text
      assert_select "input[value='Send a New Confirmation Email']", false
      assert_no_match application.uuid, response.body
      assert_no_match(/Secret essay answer/, response.body)
      assert_no_status_or_forbidden_words(main_text)

      # Direct POST inside the hour is refused (422), names the time, sends/stamps/logs nothing.
      assert_no_difference "ProspectiveApplicationLog.count" do
        assert_no_enqueued_emails do
          post volunteer_path(step: "email_verify_waiting")
        end
      end
      assert_response :unprocessable_entity
      assert_select "[data-controller=scroll-to-top]"
      assert_match "Fri May 15 @ 13:00", main_text
      assert_equal sent_at, application.reload.email_verification_sent_at
    end

    # After the hour: resend button appears; POST sends, stamps, logs, and goes to check_inbox.
    travel_to Time.zone.local(2026, 5, 15, 13, 0, 0) do
      get volunteer_path(step: "email_verify_waiting")
      assert_response :success
      assert_select "main .btn-primary[value='Send a New Confirmation Email']", count: 1
      assert_no_match application.uuid, response.body

      assert_enqueued_emails 1 do
        post volunteer_path(step: "email_verify_waiting")
      end

      assert_response :see_other
      assert_redirected_to volunteer_path(step: "check_inbox")

      application.reload
      assert_in_delta Time.zone.local(2026, 5, 15, 13, 0, 0), application.email_verification_sent_at, 2.seconds
      log = application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_EMAIL_VERIFICATION_SENT).last
      assert_not_nil log
      assert_equal({ "email" => "waiting.verify@example.com" }, log.data)
      assert_nil log.person_id
    end
  end

  test "email verification resend POST shares the 5-per-minute email rate limit" do
    open_application(true)

    application = ProspectiveApplication.create!(
      email: "resend.limit@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY,
      email_verification_sent_at: Time.zone.local(2026, 5, 15, 12, 0, 0)
    )

    with_cache_store do
      travel_to Time.zone.local(2026, 5, 15, 12, 30, 0) do
        complete_vetting
        submit_email(application.email) # 1 of 5

        4.times do
          post volunteer_path(step: "email_verify_waiting")
          assert_response :unprocessable_entity
        end

        post volunteer_path(step: "email_verify_waiting")
        assert_response :see_other
        assert_redirected_to volunteer_path(step: "email")
        assert_equal "Too many attempts. Please try again in a minute.", flash[:error]
      end
    end
  end

  test "pre-bonked and uberbonked applications show a neutral message with no word of rejection" do
    open_application(true)

    travel_to Time.zone.local(2026, 5, 15, 12, 0, 0) do
      [
        [ProspectiveApplication::STATUS_REJECT_PRE_BONK, "prebonked.app@example.com"],
        [ProspectiveApplication::STATUS_REJECT_UBERBONKED, "uberbonked.app@example.com"]
      ].each do |status, email|
        application = ProspectiveApplication.create!(
          email:,
          year: 2026,
          status:,
          why_volunteer: "Private motivation answer"
        )
        complete_vetting

        assert_no_difference "ProspectiveApplication.count" do
          assert_no_enqueued_emails do
            submit_email(email)
          end
        end

        assert_response :see_other
        assert_redirected_to volunteer_path(step: "email_application_on_file")

        follow_redirect!
        assert_response :success
        assert_select "[role=heading][aria-level='2']", text: /Application on File/
        assert_select ".box-info strong", text: /application is already on file/
        assert_select "main a[href=?]", "mailto:#{EmailAddresses::VOLUNTEER_COORDINATORS_TEAM}"
        assert_no_match(/bonk|reject|declin|deni|closed/i, main_text)
        assert_no_match(/Private motivation answer/, response.body)
        assert_no_match application.uuid, response.body
        assert_no_status_or_forbidden_words(main_text)
      end
    end
  end

  test "other rejected application statuses show an apologetic message encouraging applying when qualified" do
    open_application(true)

    travel_to Time.zone.local(2026, 5, 15, 12, 0, 0) do
      [
        ProspectiveApplication::STATUS_REJECT_TOO_YOUNG,
        ProspectiveApplication::STATUS_REJECT_UNQUALIFIED,
        ProspectiveApplication::STATUS_REJECT_REGIONAL,
        ProspectiveApplication::STATUS_REJECT_RETURNING_RANGER
      ].each_with_index do |status, idx|
        email = "other.reject.#{idx}@example.com"
        application = ProspectiveApplication.create!(
          email:,
          year: 2026,
          status:,
          why_volunteer: "Private essay #{idx}"
        )
        complete_vetting

        assert_no_difference "ProspectiveApplication.count" do
          assert_no_enqueued_emails do
            submit_email(email)
          end
        end

        assert_response :see_other
        assert_redirected_to volunteer_path(step: "email_application_closed")

        follow_redirect!
        assert_response :success
        assert_select "[role=heading][aria-level='2']", text: /Application Status/
        assert_select ".box-info strong", text: /We are sorry/
        assert_match(/encourage you to apply again once you meet the qualifications/i, main_text)
        assert_select "main .btn-primary", count: 1
        assert_no_match(/Private essay/, response.body)
        assert_no_match application.uuid, response.body
        assert_no_status_or_forbidden_words(main_text)
      end
    end
  end

  test "an application left unfinished before July 1 is found again after the rollover, not started twice" do
    open_application(true)
    application = ProspectiveApplication.create!(
      email: "june.starter@example.com", year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION
    )

    travel_to Time.zone.local(2026, 8, 10, 12, 0, 0) do
      post volunteer_path(step: "cycle_notice"), params: { volunteer_vetting_form: { cycle_continue: "yes" } }
      complete_vetting(years: ["2025"])

      assert_no_difference "ProspectiveApplication.count" do
        assert_enqueued_emails 1 do
          submit_email("june.starter@example.com")
        end
      end
      assert_redirected_to volunteer_path(step: "email_link_sent")
      assert_equal 1, application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_APPLICATION_LINK_SENT).count
    end
  end

  test "other active application statuses email the link at most once an hour and leak nothing about the application" do
    open_application(true)

    application = ProspectiveApplication.create!(
      email: "pending.known@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_PENDING,
      why_volunteer: "My secret pending answer",
      handles: "SecretHandleOne\nSecretHandleTwo"
    )

    travel_to Time.zone.local(2026, 5, 15, 12, 0, 0) do
      complete_vetting

      assert_no_difference "ProspectiveApplication.count" do
        assert_enqueued_emails 1 do
          submit_email("pending.known@example.com")
        end
      end

      assert_response :see_other
      assert_redirected_to volunteer_path(step: "email_link_sent")

      follow_redirect!
      assert_response :success
      assert_select "[role=heading][aria-level='2']", text: /Application Link Emailed/
      assert_select ".box-info strong", text: /We emailed your application link\./
      assert_no_match application.uuid, response.body
      assert_no_match(/My secret pending answer/, response.body)
      assert_no_match(/SecretHandleOne/, response.body)
      assert_no_status_or_forbidden_words(main_text)

      assert_equal 1, application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_APPLICATION_LINK_SENT).count
    end

    # Second request inside the hour sends nothing and writes no new log row.
    travel_to Time.zone.local(2026, 5, 15, 12, 45, 0) do
      assert_no_difference "ProspectiveApplicationLog.count" do
        assert_no_enqueued_emails do
          submit_email("pending.known@example.com")
        end
      end

      assert_response :see_other
      assert_redirected_to volunteer_path(step: "email_link_sent")

      follow_redirect!
      assert_response :success
      assert_select ".box-info strong", text: /We already emailed your application link\./
      assert_includes main_text, "No new email was sent."
      assert_includes main_text, "in about 15 minutes"
    end

    # After an hour has passed, a new request sends the link again and logs it.
    travel_to Time.zone.local(2026, 5, 15, 13, 0, 0) do
      assert_difference "ProspectiveApplicationLog.count", 1 do
        assert_enqueued_emails 1 do
          submit_email("pending.known@example.com")
        end
      end

      assert_response :see_other
      assert_redirected_to volunteer_path(step: "email_link_sent")
    end
  end

  test "with a duplicate row and a pending row for one address, the pending row decides" do
    open_application(true)

    pending_app = nil
    travel_to Time.zone.local(2026, 5, 10, 12, 0, 0) do
      pending_app = ProspectiveApplication.create!(
        email: "dup.and.pending@example.com",
        year: 2026,
        status: ProspectiveApplication::STATUS_PENDING
      )
    end

    travel_to Time.zone.local(2026, 5, 12, 12, 0, 0) do
      ProspectiveApplication.create!(
        email: "dup.and.pending@example.com",
        year: 2026,
        status: ProspectiveApplication::STATUS_DUPLICATE
      )
    end

    travel_to Time.zone.local(2026, 5, 15, 12, 0, 0) do
      complete_vetting

      assert_no_difference "ProspectiveApplication.count" do
        assert_enqueued_emails 1 do
          submit_email("dup.and.pending@example.com")
        end
      end

      assert_response :see_other
      assert_redirected_to volunteer_path(step: "email_link_sent")
      assert_equal 1, pending_app.audit_logs.where(action: ProspectiveApplicationLog::ACTION_APPLICATION_LINK_SENT).count
    end
  end

  test "an application from a previous intake year does not block a new application in this intake year" do
    open_application(true)

    ProspectiveApplication.create!(
      email: "last.year@example.com",
      year: 2025,
      status: ProspectiveApplication::STATUS_REJECT_PRE_BONK
    )

    travel_to Time.zone.local(2026, 5, 15, 12, 0, 0) do
      complete_vetting

      submit_email("last.year@example.com")
      assert_response :see_other
      assert_redirected_to volunteer_path(step: "email_confirm")
    end
  end
end
