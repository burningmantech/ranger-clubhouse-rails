# frozen_string_literal: true

# Sent by CheetahCubGraduationJob, a few minutes after Mentoring › Cheetah
# Cubs restores a Cheetah Cub to active status. From the do-not-reply
# address, as SES sends only from an address it has verified; a reply reaches
# the Mentor cadre.
class CheetahCubGraduationMailer < ApplicationMailer
  def notify(person:)
    liquid_assigns.merge!(person: { callsign: person.callsign }, mentor_email: EmailAddresses::MENTOR_CADRE)

    mail(
      from: do_not_reply_from("Ranger Mentor Cadre"),
      reply_to: EmailAddresses::MENTOR_CADRE,
      to: person.email,
      subject: liquid_subject
    )
  end
end
