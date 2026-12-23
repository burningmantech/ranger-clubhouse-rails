# frozen_string_literal: true

# Deletes the stored values of six settings nothing in the Clubhouse acts on.
# ThankYouCardsHash is a password hash, and a redacted copy blanks only the
# credentials the Clubhouse still defines, so its row must not outlive it.
#
# Loading the mail templates takes the "Signups without OT" row out of the Daily
# Report. Wording edited in the Clubhouse is left as it is.
class RemoveUnusedSettings < ActiveRecord::Migration[8.1]
  NAMES = %w[
    OnlineCourseDisabledAllowSignups
    RangerFeedbackFormUrl
    RangerPersonalVehiclePolicyUrl
    RangerPoliciesUrl
    ShiftSignupFromEmail
    ThankYouCardsHash
  ].freeze

  class MigrationSetting < ActiveRecord::Base
    self.table_name = "setting"
  end

  def up
    MigrationSetting.where(name: NAMES).delete_all
    MailTemplateSeeds.load!
  end

  # The values are gone. An older release reads a missing row as unset.
  def down
  end
end
