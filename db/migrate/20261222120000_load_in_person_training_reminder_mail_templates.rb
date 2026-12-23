# frozen_string_literal: true

# Loads the wording of the weekly In-Person Training reminder and its summary
# for the Volunteer Coordinators. Loading again is safe: wording edited in the
# Clubhouse is left as it is.
class LoadInPersonTrainingReminderMailTemplates < ActiveRecord::Migration[8.1]
  TAGS = %w[in_person_training_reminder_mailer/notify in_person_training_reminder_mailer/summary].freeze

  def up
    MailTemplateSeeds.load!
  end

  def down
    MailTemplate.where(tag: TAGS).delete_all
  end
end
