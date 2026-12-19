# frozen_string_literal: true

require "test_helper"

class ProspectiveApplicationKnownAddressTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers

  teardown do
    travel_back
    Current.reset
  end

  test "latest_for_intake returns the newest non-duplicate application in that intake year" do
    older = nil
    newer = nil
    duplicate = nil

    travel_to Time.zone.local(2026, 4, 1, 10, 0, 0) do
      older = ProspectiveApplication.create!(
        email: "multi@example.com",
        year: 2026,
        status: ProspectiveApplication::STATUS_REJECT_TOO_YOUNG
      )
    end

    travel_to Time.zone.local(2026, 4, 2, 10, 0, 0) do
      newer = ProspectiveApplication.create!(
        email: "multi@example.com",
        year: 2026,
        status: ProspectiveApplication::STATUS_PENDING
      )
    end

    travel_to Time.zone.local(2026, 4, 3, 10, 0, 0) do
      duplicate = ProspectiveApplication.create!(
        email: "multi@example.com",
        year: 2026,
        status: ProspectiveApplication::STATUS_DUPLICATE
      )
    end

    assert_equal newer, ProspectiveApplication.latest_for_intake(email: "  MULTI@Example.COM ", year: 2026)
    assert_not_equal older, ProspectiveApplication.latest_for_intake(email: "multi@example.com", year: 2026)
    assert_not_equal duplicate, ProspectiveApplication.latest_for_intake(email: "multi@example.com", year: 2026)
  end

  test "latest_for_intake ignores other intake years and returns nil when only duplicates exist" do
    ProspectiveApplication.create!(
      email: "prior@example.com",
      year: 2025,
      status: ProspectiveApplication::STATUS_PENDING
    )
    ProspectiveApplication.create!(
      email: "prior@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_DUPLICATE
    )

    assert_nil ProspectiveApplication.latest_for_intake(email: "prior@example.com", year: 2026)
  end

  test "email verification resend is blocked inside one hour and allowed once an hour has passed" do
    sent_at = Time.zone.local(2026, 5, 15, 12, 0, 0)
    application = ProspectiveApplication.create!(
      email: "verify.cooldown@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY,
      email_verification_sent_at: sent_at
    )

    assert_equal sent_at + 1.hour, application.email_verification_resend_available_at
    assert_not application.can_resend_email_verification?(now: sent_at + 59.minutes + 59.seconds)
    assert application.can_resend_email_verification?(now: sent_at + 1.hour)

    application.update_column(:email_verification_sent_at, nil)
    assert_nil application.email_verification_resend_available_at
    assert application.can_resend_email_verification?(now: sent_at)
  end

  test "application link resend reads the newest application-link-sent log row against Current.time" do
    application = ProspectiveApplication.create!(
      email: "link.cooldown@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_PENDING
    )

    travel_to Time.zone.local(2026, 5, 15, 12, 0, 0) do
      assert application.can_resend_application_link?

      ProspectiveApplicationLog.record(
        application.id,
        ProspectiveApplicationLog::ACTION_EMAIL_VERIFICATION_SENT,
        { "email" => application.email }
      )
      assert application.can_resend_application_link?

      ProspectiveApplicationLog.record(
        application.id,
        ProspectiveApplicationLog::ACTION_APPLICATION_LINK_SENT,
        { "email" => application.email }
      )
      assert_not application.can_resend_application_link?
    end

    travel_to Time.zone.local(2026, 5, 15, 12, 59, 59) do
      assert_not application.can_resend_application_link?
    end

    travel_to Time.zone.local(2026, 5, 15, 13, 0, 0) do
      assert application.can_resend_application_link?
    end
  end
end
