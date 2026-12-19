# frozen_string_literal: true

# View helpers for the public volunteer application page.
module VolunteerHelper
  VOLUNTEER_STEP_TITLES = [
    "Check You Qualify",
    "Confirm Email",
    "Your Application"
  ].freeze

  # Maps each VolunteerController step to its part index. Closed, not-found,
  # and rate-limited pages are omitted so they show no progress chips.
  VOLUNTEER_STEP_POSITIONS = {
    "start" => 0,
    "cycle_notice" => 0,
    "reason" => 0,
    "age" => 0,
    "attended" => 0,
    "years" => 0,
    "stop_cycle" => 0,
    "stop_training" => 0,
    "stop_returning" => 0,
    "stop_age" => 0,
    "stop_attended" => 0,
    "email" => 1,
    "email_ranger" => 1,
    "email_applicant" => 1,
    "email_account_continue" => 1,
    "email_account_exists" => 1,
    "email_verify_waiting" => 1,
    "email_application_on_file" => 1,
    "email_application_closed" => 1,
    "email_link_sent" => 1,
    "email_confirm" => 1,
    "check_inbox" => 1,
    "confirm" => 1,
    "confirm_invalid" => 1,
    "application" => 2
  }.freeze

  def volunteer_step_chips(step)
    step_chips(VOLUNTEER_STEP_TITLES, current: VOLUNTEER_STEP_POSITIONS[step], label: "Application progress")
  end

  def volunteer_question_prompt(wording)
    return if wording&.prompt.blank?

    tag.p(wording.prompt, class: "mb-3 font-medium text-heading")
  end

  def volunteer_review_start_date(year)
    "#{month_day_format(Date.new(year, *IntakeCycle::START))}, #{year}"
  end

  def volunteer_state_options(country)
    options = CountryStateHelper::STATES_BY_COUNTRY[country.to_s.upcase.to_sym]
    options ? [["\u2014", ""], *options] : []
  end

  def volunteer_state_label(country)
    CountryStateHelper::STATE_LABELS[country.to_s.upcase.to_sym] || "State / Province"
  end

  def volunteer_country_name(code)
    CountryStateHelper::COUNTRY_LABELS[code] || code
  end

  # Escaped plain text with line breaks preserved, or "—" when blank.
  def volunteer_multiline_text(text)
    return value_or_dash(text) if text.blank?

    safe_join(text.to_s.gsub("\r\n", "\n").tr("\r", "\n").split("\n"), tag.br)
  end

  def volunteer_events_attended_text(application)
    value_or_dash(application.all_events.sort.reverse.join(", "))
  end

  def volunteer_mailing_address_lines(application)
    city_line = [
      [application.city.presence, application.state.presence].compact.join(", ").presence,
      application.postal_code.presence
    ].compact.join(" ").presence
    country_line = volunteer_country_name(application.country).presence

    [application.street.presence, city_line, country_line].compact
  end

  # Plain-language description of an application's current status for the
  # applicant's own page (/volunteer/:id). Never exposes internal VC jargon or
  # rejection details for bonked statuses.
  def volunteer_application_status_message(application)
    case application.status
    when ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY
      "We are waiting for you to confirm your email address. Check your inbox for the confirmation email."
    when ProspectiveApplication::STATUS_QUEUED
      "Your application for the #{application.year} Burning Man event has been received and is in the queue for review."
    when ProspectiveApplication::STATUS_PENDING
      "Your application for the #{application.year} Burning Man event has been received and is awaiting review by the Volunteer Coordinators."
    when ProspectiveApplication::STATUS_HANDLE_CHECK
      "Your application is being reviewed and your callsigns are being checked."
    when ProspectiveApplication::STATUS_APPROVED
      "Your application has been approved and your Ranger Secret Clubhouse account is being prepared."
    when ProspectiveApplication::STATUS_CREATED
      "Your application has been approved and your Ranger Secret Clubhouse account is ready. Sign in to the Clubhouse to get started."
    when ProspectiveApplication::STATUS_MORE_HANDLES
      "The Volunteer Coordinators have requested five new callsigns for your application."
    when ProspectiveApplication::STATUS_HOLD_PII_ISSUE
      "The Volunteer Coordinators need updated contact information for your application."
    when ProspectiveApplication::STATUS_HOLD_QUALIFICATION_ISSUE
      "The Volunteer Coordinators need confirmation of your Burning Man event attendance."
    when ProspectiveApplication::STATUS_HOLD_AGE_ISSUE
      "The Volunteer Coordinators need confirmation that you meet the age requirement."
    when ProspectiveApplication::STATUS_HOLD_RRN_CHECK
      "The Volunteer Coordinators are verifying your Regional Ranger experience."
    when ProspectiveApplication::STATUS_HOLD_WHY_RANGER_QUESTION
      "The Volunteer Coordinators have a question about your application answers."
    when ProspectiveApplication::STATUS_REJECT_PRE_BONK, ProspectiveApplication::STATUS_REJECT_UBERBONKED
      "An application is on file. Please contact the Ranger Volunteer Coordinators for more information."
    when ProspectiveApplication::STATUS_REJECT_TOO_YOUNG, ProspectiveApplication::STATUS_REJECT_UNQUALIFIED,
         ProspectiveApplication::STATUS_REJECT_REGIONAL, ProspectiveApplication::STATUS_REJECT_RETURNING_RANGER
      "We are sorry, but we are not able to move forward with your application for this cycle. We encourage you to apply again once you meet the qualifications for becoming a Black Rock Ranger."
    when ProspectiveApplication::STATUS_DUPLICATE
      "We are sorry, but we are not able to move forward with this application. Please contact the Ranger Volunteer Coordinators if you have questions."
    else
      "Your application is on file. Please contact the Ranger Volunteer Coordinators if you have questions."
    end
  end
end
