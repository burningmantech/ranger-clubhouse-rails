# frozen_string_literal: true

require "test_helper"

class VolunteerApplicationTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  CONTACT_ATTRS = {
    first_name: "Maya", last_name: "Sandstorm", street: "123 Playa Way", city: "Reno",
    state: "NV", postal_code: "89501", country: "US", phone: "(775) 555-0199"
  }.freeze

  setup do
    travel_to Time.zone.local(2026, 5, 15, 12, 0, 0)
    Current.reset
  end

  teardown do
    Current.reset
    travel_back
  end

  test "email_outcome puts a blocking account first, then this year's application, then a continuing account, then new" do
    ranger = person(:active_ranger)
    create_application(ranger.email, ProspectiveApplication::STATUS_PENDING)
    assert_equal :account_ranger, VolunteerApplication.email_outcome(ranger.email, 2026)

    auditor = person(:auditor_ranger)
    assert_equal :account_continue, VolunteerApplication.email_outcome(auditor.email, 2026)
    create_application(auditor.email, ProspectiveApplication::STATUS_PENDING)
    assert_equal :application_link, VolunteerApplication.email_outcome(auditor.email, 2026)

    assert_equal :new, VolunteerApplication.email_outcome("nobody.yet@example.com", 2026)

    {
      ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY => :application_verify,
      ProspectiveApplication::STATUS_REJECT_UBERBONKED => :application_on_file,
      ProspectiveApplication::STATUS_REJECT_TOO_YOUNG => :application_closed,
      ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION => :application_link
    }.each do |status, outcome|
      email = "#{status}@example.com"
      create_application(email, status)
      assert_equal outcome, VolunteerApplication.email_outcome(email, 2026), status
    end
  end

  test "application_for_email falls back to last intake year's application only while it is unfinished" do
    unfinished = create_application("unfinished@example.com", ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION, year: 2025)
    create_application("submitted@example.com", ProspectiveApplication::STATUS_PENDING, year: 2025)

    assert_equal unfinished, VolunteerApplication.application_for_email("unfinished@example.com", 2026)
    assert_nil VolunteerApplication.application_for_email("submitted@example.com", 2026)

    this_year = create_application("unfinished@example.com", ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY)
    assert_equal this_year, VolunteerApplication.application_for_email("unfinished@example.com", 2026)
  end

  test "request_verification creates an email-verify row with its log and emails the verification" do
    answers = { "over_18" => "yes", "years" => %w[2024 2015] }

    assert_difference "ProspectiveApplicationLog.count", 1 do
      assert_enqueued_emails 1 do
        VolunteerApplication.request_verification(email: "fresh@example.com", answers:, intake_year: 2026, outcome: :new)
      end
    end

    application = ProspectiveApplication.find_by!(email: "fresh@example.com")
    assert_equal ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY, application.status
    assert_equal "2015;2024", application.events_attended
    assert application.is_over_18
    assert_nil application.bpguid
    assert_equal Current.time.to_i, application.email_verification_sent_at.to_i
    log = application.audit_logs.sole
    assert_equal ProspectiveApplicationLog::ACTION_EMAIL_VERIFICATION_SENT, log.action
    assert_equal({ "email" => "fresh@example.com" }, log.data)
  end

  test "request_verification carries a continuing account's BPGUID" do
    auditor = person(:auditor_ranger)
    auditor.update_column(:bpguid, "AUDITOR-BPGUID")

    VolunteerApplication.request_verification(email: auditor.email, answers: { "years" => ["2024"] },
                                              intake_year: 2026, outcome: :account_continue)

    assert_equal "AUDITOR-BPGUID", ProspectiveApplication.find_by!(email: auditor.email).bpguid
  end

  test "request_verification tells a blocking account's holder by email and writes no row" do
    ranger = person(:active_ranger)

    assert_no_difference ["ProspectiveApplication.count", "ProspectiveApplicationLog.count"] do
      assert_enqueued_email_with AccountNoticeMailer, :volunteer_attempt, args: ->(args) { args.first[:person] == ranger } do
        VolunteerApplication.request_verification(email: ranger.email, answers: {}, intake_year: 2026,
                                                  outcome: :account_ranger)
      end
    end
  end

  test "resend_verification emails only when the resend is allowed" do
    application = create_application("resend@example.com", ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY,
                                     email_verification_sent_at: 10.minutes.ago)

    assert_no_enqueued_emails do
      assert_equal :cooldown, VolunteerApplication.resend_verification(application)
    end

    application.update_column(:email_verification_sent_at, 2.hours.ago)
    assert_enqueued_emails 1 do
      assert_equal :sent, VolunteerApplication.resend_verification(application)
    end

    application.update_column(:status, ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION)
    assert_no_enqueued_emails do
      assert_equal :status_changed, VolunteerApplication.resend_verification(application)
    end
  end

  test "confirm_email emails the application link once" do
    application = create_application("confirm@example.com", ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY)

    assert_enqueued_email_with ProspectiveApplication::ApplicationLinkMailer, :notify, args: for_application(application) do
      assert VolunteerApplication.confirm_email(application)
    end
    assert_equal ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION, application.reload.status

    assert_no_enqueued_emails do
      assert_equal false, VolunteerApplication.confirm_email(application)
    end
  end

  test "send_application_link emails the link at most once an hour" do
    application = create_application("link@example.com", ProspectiveApplication::STATUS_PENDING)

    assert_enqueued_email_with ProspectiveApplication::ApplicationLinkMailer, :notify, args: for_application(application) do
      assert VolunteerApplication.send_application_link(application)
    end

    assert_no_enqueued_emails do
      assert_equal false, VolunteerApplication.send_application_link(application)
    end
  end

  test "submit emails the receipt on the first submit only, and nothing when the details are refused" do
    application = create_application("submit@example.com", ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION)

    assert_no_enqueued_emails do
      assert_equal false, VolunteerApplication.submit(application, VolunteerApplicationForm.new(CONTACT_ATTRS.merge(phone: "")))
    end

    assert_enqueued_email_with ProspectiveApplication::ApplicationReceivedMailer, :notify, args: for_application(application) do
      assert_equal :submitted, VolunteerApplication.submit(application, VolunteerApplicationForm.new(CONTACT_ATTRS))
    end
    assert_equal ProspectiveApplication::STATUS_PENDING, application.reload.status

    assert_no_enqueued_emails do
      assert_equal :already_submitted, VolunteerApplication.submit(application, VolunteerApplicationForm.new(CONTACT_ATTRS))
    end
  end

  private

  def for_application(application)
    ->(args) { args.first[:application] == application }
  end

  def create_application(email, status, year: 2026, **attrs)
    ProspectiveApplication.create!(email:, year:, status:, **attrs)
  end
end
