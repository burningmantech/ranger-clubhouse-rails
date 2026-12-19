# frozen_string_literal: true

# Decides what the applicant's private link (/volunteer/:uuid) shows and which
# fields it may save for a given ProspectiveApplication status.
#
# Permissions always come from the application's current status on the server,
# never from a posted step parameter or hidden field.
class VolunteerApplicationLink
  HoldSpec = Data.define(:status, :step, :next_status, :heading, :icon, :summary, :flash_message)

  HOLD_SPECS = {
    ProspectiveApplication::STATUS_HOLD_QUALIFICATION_ISSUE => HoldSpec.new(
      status: ProspectiveApplication::STATUS_HOLD_QUALIFICATION_ISSUE,
      step: "events_attended",
      next_status: ProspectiveApplication::STATUS_PENDING,
      heading: "Confirm Your Event Attendance",
      icon: "calendar-days",
      summary: "The Volunteer Coordinators asked you to confirm the Burning Man events you have attended.",
      flash_message: "Event attendance saved. Your application is back with the Volunteer Coordinators for review."
    ),
    ProspectiveApplication::STATUS_HOLD_PII_ISSUE => HoldSpec.new(
      status: ProspectiveApplication::STATUS_HOLD_PII_ISSUE,
      step: "contact_details",
      next_status: ProspectiveApplication::STATUS_PENDING,
      heading: "Update Your Contact Details",
      icon: "address-card",
      summary: "The Volunteer Coordinators asked you to update your contact details.",
      flash_message: "Contact details saved. Your application is back with the Volunteer Coordinators for review."
    ),
    ProspectiveApplication::STATUS_HOLD_WHY_RANGER_QUESTION => HoldSpec.new(
      status: ProspectiveApplication::STATUS_HOLD_WHY_RANGER_QUESTION,
      step: "why_volunteer",
      next_status: ProspectiveApplication::STATUS_PENDING,
      heading: "Update Your Why Become a Ranger Answer",
      icon: "file-pen",
      summary: "The Volunteer Coordinators have a question about your answer to why you wish to become a Ranger.",
      flash_message: "Answer saved. Your application is back with the Volunteer Coordinators for review."
    ),
    ProspectiveApplication::STATUS_MORE_HANDLES => HoldSpec.new(
      status: ProspectiveApplication::STATUS_MORE_HANDLES,
      step: "more_handles",
      next_status: ProspectiveApplication::STATUS_HANDLE_CHECK,
      heading: "New Callsigns",
      icon: "id-badge",
      summary: "The Volunteer Coordinators could not approve any of your previous callsigns and need five new ones.",
      flash_message: "Callsigns saved. Your new callsigns are with the Volunteer Coordinators for review."
    )
  }.freeze

  # Closed until switched on, and always closed on the training server. While
  # closed, /volunteer/:uuid is closed too, so no email carries the link.
  def self.open?
    Setting.get_value(Setting::VOLUNTEER_APPLICATION_ENABLED) && !Current.is_ghd_server?
  end

  attr_reader :application

  def initialize(application)
    @application = application
  end

  def mode
    return :complete_application if application.status_hold_complete_application?
    return :received if received?
    return :hold if hold_spec

    :status_only
  end

  def received?
    application.status_pending? || application.status_queued?
  end

  def hold_spec
    HOLD_SPECS[application.status]
  end

  def hold?
    hold_spec.present?
  end

  # Strong-parameter expectation for the application's current status (and
  # requested step while in complete-application or received). Returns nil when
  # nothing may be saved.
  def permitted_params_spec(step = nil)
    case mode
    when :hold
      params_spec_for_step(hold_spec.step)
    when :complete_application
      step_key = step.to_s
      params_spec_for_step(step_key) if VolunteerApplicationForm::EDITABLE_STEPS.include?(step_key)
    when :received
      step_key = step.to_s
      params_spec_for_step(step_key) if VolunteerApplicationForm::RECEIVED_EDITABLE_STEPS.include?(step_key)
    end
  end

  def form_step
    return nil unless hold_spec

    hold_spec.step == "more_handles" ? "handles" : hold_spec.step
  end

  def extra_hold_attributes
    return {} unless hold_spec

    if hold_spec.status == ProspectiveApplication::STATUS_HOLD_WHY_RANGER_QUESTION
      { why_volunteer_review: ProspectiveApplication::WHY_VOLUNTEER_REVIEW_UNREVIEWED }
    else
      {}
    end
  end

  private

  def params_spec_for_step(step)
    case step
    when "events_attended"
      { volunteer_vetting_form: [years: []] }
    when "why_volunteer"
      { volunteer_application_form: [:why_volunteer] }
    when "handles", "more_handles"
      { volunteer_application_form: VolunteerApplicationForm::HANDLE_ATTRIBUTES }
    when "known_rangers"
      { volunteer_application_form: [:known_rangers] }
    when "known_applicants"
      { volunteer_application_form: [:known_applicants] }
    when "contact_details"
      { volunteer_application_form: VolunteerApplicationForm::CONTACT_ATTRIBUTES }
    end
  end
end
