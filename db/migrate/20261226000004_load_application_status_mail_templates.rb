# frozen_string_literal: true

# Loads the wording of the emails an applicant gets when their application is
# received and when it leaves the queue for processing. Loading again is safe:
# wording edited in the Clubhouse is left as it is.
class LoadApplicationStatusMailTemplates < ActiveRecord::Migration[8.1]
  TAGS = [
    "prospective_application/application_received_mailer/notify",
    "prospective_application/application_pending_mailer/notify"
  ].freeze

  def up
    MailTemplateSeeds.load!
  end

  def down
    MailTemplate.where(tag: TAGS).delete_all
  end
end
