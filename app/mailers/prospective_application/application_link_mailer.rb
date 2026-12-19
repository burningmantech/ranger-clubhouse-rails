# frozen_string_literal: true

class ProspectiveApplication::ApplicationLinkMailer < ProspectiveApplicationMailer
  def notify(application:)
    liquid_assigns.merge!(
      year: application.year,
      vc_email: EmailAddresses::VOLUNTEER_COORDINATORS_TEAM
    )

    build_mail(application:, status: application.status)
  end
end
