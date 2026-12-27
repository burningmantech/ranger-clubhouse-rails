# frozen_string_literal: true

# The receipt for a submitted application, with a copy of its answers. The
# template says what happens next by status: queued until March, or pending,
# which is processed as it comes in.
class ProspectiveApplication::ApplicationReceivedMailer < ProspectiveApplicationMailer
  def notify(application:)
    liquid_assigns.merge!(year: application.year, answers: answers_for(application))
    build_mail(application:, status: application.status)
  end

  private

  # What the Application Received page (volunteer/_application_received) shows, in its order.
  def answers_for(application)
    helpers = ApplicationController.helpers

    [
      ["Years Attended", helpers.volunteer_events_attended_text(application)],
      ["Why Become a Ranger", application.why_volunteer.to_s.lines(chomp: true)],
      ["Callsigns", application.handle_list],
      ["Rangers You Know", application.known_rangers],
      ["Other Applicants You Know", application.known_applicants],
      ["Legal Name", application.full_name],
      ["Email", application.email],
      ["Mailing Address", helpers.volunteer_mailing_address_lines(application)],
      ["Phone", helpers.phone_format(application.phone)]
    ].map { |label, value| { label:, lines: Array(value).compact_blank.presence || ["—"] } }
  end
end
