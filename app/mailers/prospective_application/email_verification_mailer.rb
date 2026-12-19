# frozen_string_literal: true

class ProspectiveApplication::EmailVerificationMailer < ProspectiveApplicationMailer
  # The confirmation link verifies an email address, so the mail log keeps no
  # copy of the body and the template is Admin-only to edit.
  self.withhold_body_from_mail_log = true
  self.subject_values = %i[year].freeze

  DEFAULT_SUBJECT = "Confirm Your Email for Your Black Rock Ranger Application"

  def self.subject_for(year = nil)
    source = MailTemplate.find_by(tag: "#{mailer_name}/notify")&.subject
    return DEFAULT_SUBJECT if source.blank?

    MailTemplateRenderer.render(source, { year: }, escape_html: false).strip.presence || DEFAULT_SUBJECT
  end

  def notify(application:)
    @prospective_application_id = application.id
    token = application.email_verification_token

    liquid_assigns.merge!(
      confirm_url: volunteer_confirm_url(id: token),
      year: application.year,
      vc_email: EmailAddresses::VOLUNTEER_COORDINATORS_TEAM
    )

    mail(
      from: vc_from,
      to: envelope_to(application),
      subject: liquid_subject(DEFAULT_SUBJECT)
    )
  end
end
