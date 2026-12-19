# frozen_string_literal: true

# Deletes volunteer applications whose email address was never confirmed, once
# the confirmation link can no longer be used. Anyone may type an address into
# /volunteer, so these rows are not applications yet: nothing but the address
# and the vetting answers is lost, and the person can start again.
class ExpireUnconfirmedApplicationsJob < ApplicationJob
  def perform
    ProspectiveApplication
      .where(status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY)
      .where(email_verification_sent_at: ..ProspectiveApplication::EMAIL_VERIFICATION_TOKEN_LIFETIME.ago)
      .find_each(&:destroy!)
  end
end
