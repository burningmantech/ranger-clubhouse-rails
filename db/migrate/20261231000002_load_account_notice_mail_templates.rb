# frozen_string_literal: true

# Loads the wording of the three account notices (AccountNoticeMailer): the
# notes Register and the Volunteer Form send an address that already has an
# account, and the note an old address gets when a sign-in email changes. No
# deploy step runs `rails mail_templates:load`, so without this each of those
# mails would fail. Loading again is safe: wording edited in the Clubhouse is
# left as it is.
class LoadAccountNoticeMailTemplates < ActiveRecord::Migration[8.1]
  TAGS = %w[
    account_notice_mailer/register_attempt
    account_notice_mailer/volunteer_attempt
    account_notice_mailer/email_changed
  ].freeze

  def up
    MailTemplateSeeds.load!
  end

  def down
    MailTemplate.where(tag: TAGS).delete_all
  end
end
