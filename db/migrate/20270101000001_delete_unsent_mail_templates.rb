# frozen_string_literal: true

# Deletes the wording of the ten messages whose mailers were removed as never
# sent (OPT-DEAD-01). Nothing renders these rows any more, yet the Email
# Templates page still listed them, and with their mailers gone two that only
# Admins could edit became editable by Vetting Coordinators.
class DeleteUnsentMailTemplates < ActiveRecord::Migration[8.1]
  TAGS = %w[
    automatic_sign_out_mailer/notify
    contact_mailer/send_message
    notify_vc_email_change_mailer/notify
    online_course_completed_mailer/notify
    online_course_enrollment_mailer/notify
    online_course_reset_password_mailer/notify
    photos_expired_mailer/notify
    trainer_reminder_mailer/notify
    training_signup_mailer/notify
    update_mailing_list_subscriptions_mailer/notify
  ].freeze

  def up
    MailTemplate.where(tag: TAGS).delete_all
  end

  # The files these rows were loaded from are gone and no mailer would read a
  # restored row, so rolling back leaves them deleted.
  def down
  end
end
