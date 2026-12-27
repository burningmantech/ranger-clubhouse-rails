# frozen_string_literal: true

# Tells an applicant that their queued application is now being processed.
class ProspectiveApplication::ApplicationPendingMailer < ProspectiveApplicationMailer
  def notify(application:)
    liquid_assigns[:year] = application.year
    build_mail(application:, status: application.status)
  end
end
