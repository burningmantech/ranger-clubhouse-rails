# frozen_string_literal: true

# Tells an account holder, at their own address, about something done with
# that address that the page did not say aloud.
#
# Register and the Volunteer Form answer a known address the same way as an
# unknown one, so a stranger cannot learn from them which addresses hold
# accounts (owner's ruling, 2026-12-31); the holder hears of it here instead.
# An email change is told to the address it left, so a change made from a
# borrowed session is noticed by the person who can undo it.
#
# No message carries a link that signs anyone in.
class AccountNoticeMailer < ApplicationMailer
  # Register and the Volunteer Form send their note through here. An account is
  # told at most once an hour, whichever form asked, so a script cannot mail one
  # member over and over; a locked account is told nothing, since the note sends
  # it to sign in or to Forgot Password and both refuse it.
  #
  # @param kind [Symbol] :register_attempt or :volunteer_attempt
  # @param person [Person, nil] who holds the address
  def self.deliver_attempt_notice(kind, person)
    return if person.nil? || person.locked?
    return unless Rails.cache.write("account-notice/#{person.id}", true, expires_in: 1.hour, unless_exist: true)

    public_send(kind, person:).deliver_later
  end

  # Someone tried to open an auditor account with this address.
  #
  # @param person [Person] who holds the address
  def register_attempt(person:)
    notice(person)
  end

  # Someone gave this address on the Volunteer Form. What the holder is told
  # to do next depends on the account: a Ranger needs no application, an
  # applicant already has one, any other account goes to the Volunteer
  # Coordinators.
  #
  # @param person [Person] who holds the address
  def volunteer_attempt(person:)
    liquid_assigns[:kind] =
      if Person::ACTIVE_STATUSES.include?(person.status) then "ranger"
      elsif Person::APPLICANT_STATUSES.include?(person.status) then "applicant"
      else "other"
      end
    notice(person, from: vc_from)
  end

  # The account's sign-in email changed away from this address.
  #
  # @param person [Person] whose email changed
  # @param old_email [String] the address it changed from, where this goes
  # @param by_you [Boolean] whether the person changed it themselves
  def email_changed(person:, old_email:, by_you:)
    liquid_assigns[:by_you] = by_you
    notice(person, to: old_email)
  end

  private

  def notice(person, to: person.email, from: do_not_reply_from)
    liquid_assigns.merge!(
      greeting: "Hi #{person.desired_first_name}",
      support_email: EmailAddresses::TECH_CADRE,
      vc_email: EmailAddresses::VOLUNTEER_COORDINATORS_TEAM
    )

    mail(from:, to:, subject: liquid_subject)
  end
end
