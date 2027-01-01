# frozen_string_literal: true

# The public volunteer application (/volunteer): what an email address already
# has (Part 2), and the steps that write an application and email the
# applicant. Each email is enqueued after its transaction commits.
#
# VolunteerController keeps the HTTP side: session keys, step routing, and
# what the visitor reads.
module VolunteerApplication
  # Outcomes for an address that already has an account the form cannot
  # continue. They walk the same steps as a new address, so the page never says
  # an address holds an account; the account's holder hears of it by email
  # instead (owner's ruling, 2026-12-31).
  ACCOUNT_NOTE_OUTCOMES = %i[account_ranger account_applicant account_exists].freeze

  # Existing Clubhouse account statuses that are allowed to submit a new Ranger
  # application, which carries the account's BPGUID. They walk the steps a new
  # address does.
  CONTINUING_ACCOUNT_STATUSES = [
    Person::PAST_PROSPECTIVE,
    Person::AUDITOR,
    Person::ECHELON
  ].freeze

  module_function

  # Decides how Part 2 answers a normalized email address.
  # Checks accounts first (blocking statuses always win), then the newest
  # non-duplicate application in this intake year, then continuing accounts
  # (past prospective, auditor, echelon), and finally treats the address as new.
  def email_outcome(email, intake_year)
    person = Person.find_by(email:)
    if person
      return :account_ranger if Person::ACTIVE_STATUSES.include?(person.status)
      return :account_applicant if Person::APPLICANT_STATUSES.include?(person.status)
      return :account_exists unless CONTINUING_ACCOUNT_STATUSES.include?(person.status)
    end

    application = application_for_email(email, intake_year)
    if application
      return :application_verify if application.status_hold_email_verify?
      return :application_on_file if application.bonked?
      return :application_closed if application.stop_status?

      return :application_link
    end

    return :account_continue if person

    :new
  end

  # The application an address already has: this intake year's, else one left
  # unfinished in the previous intake year (started before July 1, returned to
  # after), which submitting files under the new year.
  def application_for_email(email, intake_year)
    ProspectiveApplication.latest_for_intake(email:, year: intake_year) ||
      ProspectiveApplication.latest_for_intake(email:, year: intake_year - 1)&.then { it if it.incomplete? }
  end

  # Confirms the address the visitor typed, for an outcome that reaches
  # email_confirm: an account the form cannot continue is told by email and no
  # row is written; an application still awaiting verification has its email
  # sent again once the cooldown allows; otherwise a new email-verify
  # application gets its verification email.
  #
  # A pending verification confirms on the same step an account does, so a
  # second try with an address never shows a page the other kind cannot reach.
  def request_verification(email:, answers:, intake_year:, outcome:)
    if ACCOUNT_NOTE_OUTCOMES.include?(outcome)
      AccountNoticeMailer.deliver_attempt_notice(:volunteer_attempt, Person.find_by(email:))
    elsif outcome == :application_verify
      application = application_for_email(email, intake_year)
      resend_verification(application) if application
    else
      bpguid = (Person.find_by(email:)&.bpguid if outcome == :account_continue)
      application = create_for_verification(email:, answers:, intake_year:, bpguid:)
      ProspectiveApplication::EmailVerificationMailer.notify(application:).deliver_later
    end
  end

  # @return [Symbol] ProspectiveApplication#resend_email_verification!'s result;
  #   the email goes only on :sent
  def resend_verification(application)
    result = application.resend_email_verification!
    ProspectiveApplication::EmailVerificationMailer.notify(application:).deliver_later if result == :sent
    result
  end

  # @return [Boolean] false when the application has already left email-verify
  def confirm_email(application)
    return false unless application.confirm_email!

    ProspectiveApplication::ApplicationLinkMailer.notify(application:).deliver_later
    true
  end

  # Emails the application link at most once an hour.
  # @return [Boolean] whether it was sent
  def send_application_link(application)
    sent = application.record_application_link_sent!
    ProspectiveApplication::ApplicationLinkMailer.notify(application:).deliver_later if sent
    sent
  end

  # Submits the contact details (VolunteerApplicationForm#submit_application)
  # and emails the receipt once.
  # @return [false, Symbol] false on validation error, else :submitted or
  #   :already_submitted (nothing sent)
  def submit(application, form)
    result = form.submit_application(application)
    ProspectiveApplication::ApplicationReceivedMailer.notify(application:).deliver_later if result == :submitted
    result
  end

  def create_for_verification(email:, answers:, intake_year:, bpguid: nil)
    years = Array(answers["years"]).map(&:to_i).sort

    ProspectiveApplication.transaction do
      application = ProspectiveApplication.create!(
        status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY,
        year: intake_year,
        email:,
        bpguid: bpguid.presence,
        events_attended: years.join(";"),
        is_over_18: answers["over_18"] == "yes",
        experience: ProspectiveApplication.experience_for_years(years),
        prospective_questionnaire: ProspectiveQuestionnaire.active_version,
        email_verification_sent_at: Current.time
      )
      ProspectiveApplicationLog.record(
        application.id,
        ProspectiveApplicationLog::ACTION_EMAIL_VERIFICATION_SENT,
        { "email" => application.email }
      )
      application
    end
  end
  private_class_method :create_for_verification
end
