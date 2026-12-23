# frozen_string_literal: true

# The weekly In-Person Training reminder (InPersonTrainingReminderJob): one
# message to each person, and the list of them to the Volunteer Coordinators.
class InPersonTrainingReminderMailer < ApplicationMailer
  # @param person [Person] who has on-playa shifts and no In-Person Training sign-up
  # @param art [Boolean] whether they are signed up for an ART, which does not count
  def notify(person:, art:)
    liquid_assigns.merge!(
      greeting: "Hi #{person.desired_first_name}",
      training_url: me_available_sign_up_position_url(position_id: Position::TRAINING),
      art:
    )

    mail(from: vc_from, to: person.email, subject: liquid_subject)
  end

  # SuppressedRecipientsInterceptor holds the reminder to an address that bounced
  # or reported a Clubhouse email as spam, so the list names whoever got none.
  #
  # @param people [Array<Person>] who needs the training, in the order to list them
  def summary(people:)
    suppressed = EmailSuppression.suppressed(people.map(&:email))
    liquid_assigns[:unreachable] = people.filter_map { |person| person.callsign if suppressed.include?(person.email) }
    liquid_assigns[:people] = people.map do |person|
      years = person.years_as_ranger

      { callsign: person.callsign, url: person_url(person), status: person.status,
        years: years.size, latest_year: years.max || "—" }
    end

    mail(from: vc_from, to: EmailAddresses::VOLUNTEER_COORDINATORS_TEAM, subject: liquid_subject)
  end
end
