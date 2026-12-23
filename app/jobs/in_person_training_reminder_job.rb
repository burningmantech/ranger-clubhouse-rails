# frozen_string_literal: true

# Reminds everyone with an on-playa shift ahead of them, and no In-Person
# Training, that they need it, and sends the Volunteer Coordinators the list.
class InPersonTrainingReminderJob < ApplicationJob
  def perform
    rows = Training::MissingInPersonReport.execute(Current.year)
    return if rows.empty?

    reminders = rows.map { |row| InPersonTrainingReminderMailer.notify(person: row.person, art: row.art) }

    # Queued together, so a failure here sends nothing and the job can be run again.
    ActionMailer.deliver_all_later(*reminders, InPersonTrainingReminderMailer.summary(people: rows.map(&:person)))
  end
end
