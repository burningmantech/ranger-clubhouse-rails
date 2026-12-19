# frozen_string_literal: true

require "test_helper"

class ExpireUnconfirmedApplicationsJobTest < ActiveSupport::TestCase
  test "perform deletes only unconfirmed applications whose link has expired" do
    lifetime = ProspectiveApplication::EMAIL_VERIFICATION_TOKEN_LIFETIME
    expired = create_application(ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY, lifetime.ago - 1.minute)
    waiting = create_application(ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY, lifetime.ago + 1.hour)
    confirmed = create_application(ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION, lifetime.ago - 1.day)

    ExpireUnconfirmedApplicationsJob.perform_now

    assert_not ProspectiveApplication.exists?(expired.id)
    assert ProspectiveApplication.exists?(waiting.id)
    assert ProspectiveApplication.exists?(confirmed.id)
  end

  private

  def create_application(status, sent_at)
    ProspectiveApplication.create!(status:, year: 2026, email: "#{SecureRandom.hex(4)}@example.com",
                                   events_attended: "2024", is_over_18: true,
                                   email_verification_sent_at: sent_at)
  end
end
