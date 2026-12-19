# frozen_string_literal: true

# Loads the wording of the email-verification and application-link emails sent
# during the public volunteer application flow. Loading again is safe: wording
# edited in the Clubhouse is left as it is.
class LoadVolunteerApplicationMailTemplates < ActiveRecord::Migration[8.1]
  TAGS = [
    "prospective_application/email_verification_mailer/notify",
    "prospective_application/application_link_mailer/notify"
  ].freeze

  def up
    MailTemplateSeeds.load!
  end

  def down
    MailTemplate.where(tag: TAGS).delete_all
  end
end
