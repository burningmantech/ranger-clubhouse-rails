# frozen_string_literal: true

# The public front door for applying to become a Black Rock Ranger.
#
# Follows RegisterController's stepped shape (step in ?step=, POST answered
# with a redirect, closed page as an ordinary 200) and VouchersController's
# secrecy (ignores any sign-in cookie, never stored, never indexed, no
# referrer).
class VolunteerController < ApplicationController
  allow_unauthenticated_access
  # A sign-in cookie on this browser has nothing to do with the application:
  # a signed-in past prospective must still reach the page, and a signed-in VC
  # opening an applicant's link must never be recorded as the author.
  skip_before_action :set_current_user
  skip_before_action :build_menu_items

  before_action :set_request_context
  before_action :set_privacy_headers
  before_action :halt_if_closed

  # Rails captures `store: cache_store` when the class loads, which pins tests
  # to the boot-time NullStore. Delegating to Rails.cache per request uses Redis
  # in production and lets tests swap in a MemoryStore with CacheTestHelper.
  module CurrentCacheStore
    def self.increment(*, **) = Rails.cache.increment(*, **)
  end

  # Part 1 posts up to five times in a minute; 30 leaves room for going back
  # and forth while stopping scripted probing.
  rate_limit to: 30, within: 1.minute, only: :create,
             if: -> { vetting_post? },
             name: "vetting",
             store: CurrentCacheStore,
             with: -> {
               redirect_to volunteer_path(step: postable_step || "start"), status: :see_other,
                           error: "Too many attempts. Please try again in a minute."
             }

  # The email step looks up addresses and sends verification emails, so it keeps
  # its own tighter counter separate from vetting.
  rate_limit to: 5, within: 1.minute, only: :create,
             if: -> { email_post? },
             name: "email",
             store: CurrentCacheStore,
             with: -> {
               redirect_to volunteer_path(step: "email"), status: :see_other,
                           error: "Too many attempts. Please try again in a minute."
             }

  rate_limit to: 30, within: 1.minute, only: %i[confirm verify],
             name: "confirm",
             store: CurrentCacheStore,
             with: -> { render_rate_limited }

  rate_limit to: 30, within: 1.minute, only: :application,
             name: "application",
             store: CurrentCacheStore,
             with: -> { render_rate_limited }

  rate_limit to: 30, within: 1.minute, only: :update,
             name: "application_save",
             store: CurrentCacheStore,
             with: -> { render_rate_limited }

  SESSION_KEY = :volunteer
  SENT_EMAIL_KEY = :volunteer_sent_email
  LINK_NOT_SENT_KEY = :volunteer_link_not_sent
  VETTING_ANSWER_KEYS = %w[reason over_18 attended years].freeze
  ANSWER_KEYS = (VETTING_ANSWER_KEYS + %w[email account_continue_email]).freeze

  # Existing Clubhouse account statuses that are allowed to submit a new Ranger
  # application after confirming they want to continue.
  CONTINUING_ACCOUNT_STATUSES = [
    Person::PAST_PROSPECTIVE,
    Person::AUDITOR,
    Person::ECHELON
  ].freeze

  # Vetting steps that accept POST submissions, in order.
  VETTING_STEPS = %w[cycle_notice reason age attended years].freeze

  # Email confirmation steps that accept POST submissions. Every step here sits
  # under the "email" rate limit (5 requests per minute).
  EMAIL_STEPS = %w[email email_account_continue email_confirm email_verify_waiting].freeze

  # Known-address Part 2 result pages.
  EMAIL_OUTCOME_STEPS = %w[
    email_ranger
    email_applicant
    email_account_continue
    email_account_exists
    email_verify_waiting
    email_application_on_file
    email_application_closed
    email_link_sent
  ].freeze

  # Part 2 steps that require a validated email address stored in session.
  EMAIL_SESSION_STEPS = (EMAIL_OUTCOME_STEPS + %w[email_confirm]).freeze

  POSTABLE_STEPS = (VETTING_STEPS + EMAIL_STEPS).freeze

  # Stop pages, each with its own outcome message and single next action.
  STOP_STEPS = %w[stop_cycle stop_training stop_returning stop_age stop_attended].freeze

  # All GET-reachable steps under /volunteer. Anything else is treated as a
  # fresh arrival at the start page rather than an error, since the step
  # travels in the address bar.
  STEPS = (%w[start] + VETTING_STEPS + STOP_STEPS + %w[email] + EMAIL_SESSION_STEPS + %w[check_inbox]).freeze

  def show
    @step = STEPS.include?(params[:step]) ? params[:step] : "start"
    @form = build_form_from_session
    @first_step = @form.ended_notice? ? "cycle_notice" : "reason"

    if @step == "cycle_notice" && !@form.ended_notice?
      return redirect_to volunteer_path(step: "reason")
    end

    if @step == "check_inbox"
      @sent_email = session[SENT_EMAIL_KEY]
      return redirect_to(volunteer_path) if @sent_email.blank?

      @verification_subject = ProspectiveApplication::EmailVerificationMailer.subject_for(@form.intake_year)
      return
    end

    if (missing = missing_prerequisite_for(@step, vetting_answers, @form))
      return redirect_to volunteer_path(step: missing)
    end

    if @step == "email"
      @email_form = VolunteerEmailForm.new(email: vetting_answers["email"])
    elsif EMAIL_SESSION_STEPS.include?(@step)
      prepare_email_session_step
    end
  end

  def create
    @step = postable_step
    return redirect_to(volunteer_path, status: :see_other) unless @step

    @form = build_form_from_session

    if email_post?
      if (missing = missing_prerequisite_for(@step, vetting_answers, @form))
        return redirect_to volunteer_path(step: missing), status: :see_other
      end

      return handle_email_submission if @step == "email"
      return handle_account_continue if @step == "email_account_continue"
      return handle_email_confirmation if @step == "email_confirm"
      return handle_verification_resend if @step == "email_verify_waiting"
    end

    if @step == "cycle_notice" && !IntakeCycle.ended_notice?
      return redirect_to volunteer_path(step: "reason"), status: :see_other
    end

    @form.assign_attributes(step_params(@step))

    unless @form.valid?(@step.to_sym)
      render :show, status: :unprocessable_entity
      return
    end

    next_step = advance_from(@step, @form)
    redirect_to volunteer_path(step: next_step), status: :see_other
  end

  # GET /volunteer/confirm/:id — shows one button without mutating state, so
  # mail scanners prefetching links never confirm an email address.
  def confirm
    application = ProspectiveApplication.find_by_email_verification_token(params[:id])
    if application
      @step = "confirm"
      @confirm_token = params[:id]
      @confirm_email = application.email
    else
      @step = "confirm_invalid"
    end

    render :show
  end

  # POST /volunteer/confirm/:id — confirms the address, emails the private
  # application link once, and redirects to /volunteer/:uuid.
  def verify
    application = ProspectiveApplication.find_by_email_verification_token(params[:id])
    unless application && confirm_application_email(application)
      @step = "confirm_invalid"
      render :show, status: :unprocessable_entity
      return
    end

    ProspectiveApplication::ApplicationLinkMailer.notify(application:).deliver_later
    redirect_to volunteer_application_path(id: application.uuid), status: :see_other
  end

  # GET /volunteer/:id — the applicant's own page, keyed by UUID.
  def application
    @application = ProspectiveApplication.find_by(uuid: params[:id])
    unless @application
      @step = "not_found"
      render :show, status: :not_found
      return
    end

    @link = VolunteerApplicationLink.new(@application)
    @step = "application"
    case @link.mode
    when :complete_application
      prepare_complete_application_step
      return if performed?
    when :received
      prepare_received_application_step
    when :hold
      prepare_hold_application_step
    end

    render :show
  end

  # PATCH /volunteer/:id — saves one Part 3 application question, submits on
  # contact_details, saves an edited answer from Application Received, or
  # resolves a hold page.
  def update
    @application = ProspectiveApplication.find_by(uuid: params[:id])
    unless @application
      @step = "not_found"
      render :show, status: :not_found
      return
    end

    @link = VolunteerApplicationLink.new(@application)
    case @link.mode
    when :complete_application
      handle_complete_application_update
    when :received
      handle_received_application_update
    when :hold
      handle_hold_application_update
    else
      redirect_to volunteer_application_path(id: @application.uuid), status: :see_other
    end
  end

  private

  # The layout draws the signed-out bar whatever cookie this browser holds.
  def authenticated? = false

  # Records request IP and user agent for anonymous ActionLog audit rows without
  # touching any sign-in cookie.
  def set_request_context
    Current.ip_address = request.remote_ip
    Current.user_agent = request.user_agent
  end

  def set_privacy_headers
    no_store
    response.headers["Referrer-Policy"] = "no-referrer"
    response.headers["X-Robots-Tag"] = "noindex"
  end

  # Closed until switched on, and always closed on the training server.
  # Answered as an ordinary 200 so a closed state never writes to the Error
  # Log; a POST while closed is turned around with 303 so Turbo replaces the
  # page instead of discarding a 200 form response.
  def halt_if_closed
    return if VolunteerApplicationLink.open?

    return redirect_to(volunteer_path, status: :see_other) unless request.get? || request.head?

    @step = "closed"
    render :show
  end

  def render_rate_limited
    @step = "rate_limited"
    render :show, status: :too_many_requests
  end

  def vetting_post?
    VETTING_STEPS.include?(params[:step])
  end

  def email_post?
    EMAIL_STEPS.include?(params[:step])
  end

  def postable_step
    POSTABLE_STEPS.include?(params[:step]) ? params[:step] : nil
  end

  def vetting_answers
    stored = session[SESSION_KEY]
    stored.is_a?(Hash) ? stored.stringify_keys.slice(*ANSWER_KEYS) : {}
  end

  def store_answer(key, value)
    session[SESSION_KEY] = vetting_answers.merge(key => value)
  end

  def build_form_from_session
    VolunteerVettingForm.new(vetting_answers.slice(*VETTING_ANSWER_KEYS))
  end

  def step_params(step)
    case step
    when "cycle_notice" then params.expect(volunteer_vetting_form: [:cycle_continue])
    when "reason" then params.expect(volunteer_vetting_form: [:reason])
    when "age" then params.expect(volunteer_vetting_form: [:over_18])
    when "attended" then params.expect(volunteer_vetting_form: [:attended])
    when "years" then params.expect(volunteer_vetting_form: [years: []])
    end
  end

  def email_params
    params.expect(volunteer_email_form: [:email, :human_answer])
  end

  def application_step_params(step)
    case step
    when "why_volunteer"
      params.expect(volunteer_application_form: [:why_volunteer])
    when "handles"
      params.expect(volunteer_application_form: VolunteerApplicationForm::HANDLE_ATTRIBUTES)
    when "known_rangers"
      params.expect(volunteer_application_form: [:known_rangers])
    when "known_applicants"
      params.expect(volunteer_application_form: [:known_applicants])
    when "contact_details"
      params.expect(volunteer_application_form: VolunteerApplicationForm::CONTACT_ATTRIBUTES)
    end
  end

  def received_editable?(application)
    application.status_pending? || application.status_queued?
  end

  def build_application_years_form(application)
    VolunteerVettingForm.new(years: application.all_events, year: application.year)
  end

  def prepare_complete_application_step
    requested_step = params[:step].to_s
    @question_step = if VolunteerApplicationForm::STEPS.include?(requested_step)
                       requested_step
                     else
                       VolunteerApplicationForm.resume_step_for(@application)
                     end

    if (missing = VolunteerApplicationForm.missing_prerequisite_for(@application, @question_step))
      redirect_to volunteer_application_path(id: @application.uuid, step: missing)
      return
    end

    @editing_received = false
    @application_form = VolunteerApplicationForm.from_application(@application)
    @wording = @application.question_wording(@question_step)
  end

  def prepare_received_application_step
    requested_step = params[:step].to_s
    return unless VolunteerApplicationForm::RECEIVED_EDITABLE_STEPS.include?(requested_step)

    @editing_received = true
    @question_step = requested_step
    if @question_step == "events_attended"
      @years_form = build_application_years_form(@application)
    else
      @application_form = VolunteerApplicationForm.from_application(@application)
      @wording = @application.question_wording(@question_step)
    end
  end

  def handle_complete_application_update
    @question_step = params[:step].to_s
    unless VolunteerApplicationForm::EDITABLE_STEPS.include?(@question_step)
      return redirect_to volunteer_application_path(id: @application.uuid), status: :see_other
    end

    if (missing = VolunteerApplicationForm.missing_prerequisite_for(@application, @question_step))
      return redirect_to volunteer_application_path(id: @application.uuid, step: missing), status: :see_other
    end

    @editing_received = false
    @application_form = VolunteerApplicationForm.from_application(@application)
    @application_form.assign_attributes(application_step_params(@question_step))

    if @question_step == "contact_details"
      result = @application_form.submit_application(@application)
      unless result
        @step = "application"
        @wording = @application.question_wording(@question_step)
        render :show, status: :unprocessable_entity
        return
      end

      if result == :submitted
        ProspectiveApplication::ApplicationReceivedMailer.notify(application: @application).deliver_later
      end

      return redirect_to volunteer_application_path(id: @application.uuid), status: :see_other
    end

    unless @application_form.save_step(@application, @question_step)
      @step = "application"
      @wording = @application.question_wording(@question_step)
      render :show, status: :unprocessable_entity
      return
    end

    next_step = VolunteerApplicationForm.next_step_after(@question_step)
    redirect_to volunteer_application_path(id: @application.uuid, step: next_step), status: :see_other
  end

  def handle_received_application_update
    # A second press of "Submit Application" from a stale complete-application
    # tab must change nothing once the application has already been submitted.
    if params[:submit_application].present?
      return redirect_to volunteer_application_path(id: @application.uuid), status: :see_other
    end

    @question_step = params[:step].to_s
    unless VolunteerApplicationForm::RECEIVED_EDITABLE_STEPS.include?(@question_step)
      return redirect_to volunteer_application_path(id: @application.uuid), status: :see_other
    end

    @editing_received = true
    return handle_received_years_update if @question_step == "events_attended"

    @application_form = VolunteerApplicationForm.from_application(@application)
    @application_form.assign_attributes(application_step_params(@question_step))

    result = @application_form.save_received_step(@application, @question_step)
    unless result
      @step = "application"
      @wording = @application.question_wording(@question_step)
      render :show, status: :unprocessable_entity
      return
    end

    if result == :status_changed
      redirect_to volunteer_application_path(id: @application.uuid), status: :see_other
    else
      redirect_to volunteer_application_path(id: @application.uuid), status: :see_other,
                  success: "Answer saved."
    end
  end

  def handle_received_years_update
    @years_form = build_application_years_form(@application)
    @years_form.assign_attributes(params.expect(volunteer_vetting_form: [years: []]))

    unless @years_form.valid?(:years)
      @step = "application"
      render :show, status: :unprocessable_entity
      return
    end

    saved = ProspectiveApplication.transaction do
      @application.lock!
      next false unless received_editable?(@application)

      years = @years_form.years
      @application.update!(
        events_attended: years.join(";"),
        experience: ProspectiveApplication.experience_for_years(years)
      )
      true
    end

    if saved
      redirect_to volunteer_application_path(id: @application.uuid), status: :see_other,
                  success: "Answer saved."
    else
      redirect_to volunteer_application_path(id: @application.uuid), status: :see_other
    end
  end

  def prepare_hold_application_step
    @hold_spec = @link.hold_spec
    case @hold_spec.step
    when "events_attended"
      @years_form = build_application_years_form(@application)
    when "contact_details"
      @application_form = VolunteerApplicationForm.from_application(@application)
    when "why_volunteer"
      @application_form = VolunteerApplicationForm.from_application(@application)
      @wording = @application.question_wording("why_volunteer")
    when "more_handles"
      @application_form = VolunteerApplicationForm.for_more_handles(@application)
    end
  end

  def handle_hold_application_update
    @hold_spec = @link.hold_spec
    return handle_hold_years_update if @hold_spec.step == "events_attended"

    @application_form = if @hold_spec.step == "more_handles"
                          VolunteerApplicationForm.for_more_handles(@application)
                        else
                          VolunteerApplicationForm.from_application(@application)
                        end
    @application_form.assign_attributes(params.expect(**@link.permitted_params_spec))

    result = @application_form.save_hold_step(
      @application,
      expected_status: @hold_spec.status,
      step: @link.form_step,
      next_status: @hold_spec.next_status,
      extra_attributes: @link.extra_hold_attributes
    )

    unless result
      @step = "application"
      @wording = @application.question_wording("why_volunteer") if @hold_spec.step == "why_volunteer"
      render :show, status: :unprocessable_entity
      return
    end

    redirect_after_hold_save(result)
  end

  def handle_hold_years_update
    @years_form = build_application_years_form(@application)
    @years_form.assign_attributes(params.expect(**@link.permitted_params_spec))

    unless @years_form.valid?(:hold_years)
      @step = "application"
      render :show, status: :unprocessable_entity
      return
    end

    result = ProspectiveApplication.transaction do
      @application.lock!
      next :status_changed unless @application.status == @hold_spec.status

      years = @years_form.years
      @application.update!(
        events_attended: years.join(";"),
        experience: ProspectiveApplication.experience_for_years(years),
        status: @hold_spec.next_status
      )
      :saved
    end

    redirect_after_hold_save(result)
  end

  def redirect_after_hold_save(result)
    if result == :saved
      redirect_to volunteer_application_path(id: @application.uuid), status: :see_other,
                  success: @hold_spec.flash_message
    else
      redirect_to volunteer_application_path(id: @application.uuid), status: :see_other
    end
  end

  def handle_email_submission
    @email_form = VolunteerEmailForm.new(email_params)
    unless @email_form.valid?
      render :show, status: :unprocessable_entity
      return
    end

    session[SESSION_KEY] = vetting_answers.merge("email" => @email_form.email).except("account_continue_email")
    outcome = email_outcome(@email_form.email, @form.intake_year)
    if outcome == :application_link
      application = application_for_email(@email_form.email, @form.intake_year)
      session[LINK_NOT_SENT_KEY] = !maybe_send_application_link(application) if application
    end

    redirect_to volunteer_path(step: step_for_email_outcome(outcome)), status: :see_other
  end

  def handle_account_continue
    email = vetting_answers["email"]
    outcome = email_outcome(email, @form.intake_year)
    unless outcome == :account_continue
      return redirect_to volunteer_path(step: step_for_email_outcome(outcome)), status: :see_other
    end

    store_answer("account_continue_email", email)
    redirect_to volunteer_path(step: "email_confirm"), status: :see_other
  end

  def handle_email_confirmation
    answers = vetting_answers
    email = answers["email"]
    outcome = email_outcome(email, @form.intake_year)
    unless can_confirm_email_outcome?(outcome, email, answers)
      return redirect_to volunteer_path(step: step_for_email_outcome(outcome)), status: :see_other
    end

    bpguid = (Person.find_by(email:)&.bpguid if outcome == :account_continue)
    application = create_application_for_verification(email:, answers:, intake_year: @form.intake_year, bpguid:)
    ProspectiveApplication::EmailVerificationMailer.notify(application:).deliver_later

    session[SENT_EMAIL_KEY] = application.email
    session.delete(SESSION_KEY)
    redirect_to volunteer_path(step: "check_inbox"), status: :see_other
  end

  def handle_verification_resend
    email = vetting_answers["email"]
    outcome = email_outcome(email, @form.intake_year)
    unless outcome == :application_verify
      return redirect_to volunteer_path(step: step_for_email_outcome(outcome)), status: :see_other
    end

    application = application_for_email(email, @form.intake_year)
    return redirect_to(volunteer_path(step: "email"), status: :see_other) unless application

    case resend_verification_email(application)
    when :sent
      ProspectiveApplication::EmailVerificationMailer.notify(application:).deliver_later
      session[SENT_EMAIL_KEY] = application.email
      session.delete(SESSION_KEY)
      redirect_to volunteer_path(step: "check_inbox"), status: :see_other
    when :cooldown
      @email = email
      prepare_verify_waiting(application)
      render :show, status: :unprocessable_entity
    when :status_changed
      next_outcome = email_outcome(email, @form.intake_year)
      redirect_to volunteer_path(step: step_for_email_outcome(next_outcome)), status: :see_other
    end
  end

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

  def step_for_email_outcome(outcome)
    case outcome
    when :new then "email_confirm"
    when :account_ranger then "email_ranger"
    when :account_applicant then "email_applicant"
    when :account_continue then "email_account_continue"
    when :account_exists then "email_account_exists"
    when :application_verify then "email_verify_waiting"
    when :application_on_file then "email_application_on_file"
    when :application_closed then "email_application_closed"
    when :application_link then "email_link_sent"
    else raise ArgumentError, "Unknown email outcome: #{outcome.inspect}"
    end
  end

  def can_confirm_email_outcome?(outcome, email, answers)
    outcome == :new || (outcome == :account_continue && answers["account_continue_email"] == email)
  end

  def prepare_email_session_step
    answers = vetting_answers
    @email = answers["email"]
    outcome = email_outcome(@email, @form.intake_year)

    if @step == "email_confirm"
      unless can_confirm_email_outcome?(outcome, @email, answers)
        redirect_to volunteer_path(step: step_for_email_outcome(outcome))
        return false
      end
      return true
    end

    expected_step = step_for_email_outcome(outcome)
    unless @step == expected_step
      redirect_to volunteer_path(step: expected_step)
      return false
    end

    application = application_for_email(@email, @form.intake_year)
    prepare_verify_waiting(application) if @step == "email_verify_waiting"
    if @step == "email_link_sent" && session[LINK_NOT_SENT_KEY]
      @link_wait_minutes = application&.application_link_wait_minutes
    end

    true
  end

  def prepare_verify_waiting(application)
    @verification_subject = ProspectiveApplication::EmailVerificationMailer.subject_for(@form.intake_year)
    @resend_available_at = application.email_verification_resend_available_at
    @can_resend_verification = application.can_resend_email_verification?
  end

  def resend_verification_email(application)
    ProspectiveApplication.transaction do
      application.lock!
      return :status_changed unless application.status_hold_email_verify?
      return :cooldown unless application.can_resend_email_verification?

      application.update!(email_verification_sent_at: Current.time)
      ProspectiveApplicationLog.record(
        application.id,
        ProspectiveApplicationLog::ACTION_EMAIL_VERIFICATION_SENT,
        { "email" => application.email }
      )
      :sent
    end
  end

  def maybe_send_application_link(application)
    sent = ProspectiveApplication.transaction do
      application.lock!
      next false unless application.can_resend_application_link?

      ProspectiveApplicationLog.record(
        application.id,
        ProspectiveApplicationLog::ACTION_APPLICATION_LINK_SENT,
        { "email" => application.email }
      )
      true
    end

    ProspectiveApplication::ApplicationLinkMailer.notify(application:).deliver_later if sent
    sent
  end

  def create_application_for_verification(email:, answers:, intake_year:, bpguid: nil)
    years = Array(answers["years"]).map(&:to_i).sort

    ProspectiveApplication.transaction do
      application = ProspectiveApplication.create!(
        status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY,
        year: intake_year,
        email: email,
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

  def confirm_application_email(application)
    ProspectiveApplication.transaction do
      application.lock!
      return false unless application.status_hold_email_verify?

      application.update!(status: ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION)
      ProspectiveApplicationLog.record(
        application.id,
        ProspectiveApplicationLog::ACTION_APPLICATION_LINK_SENT,
        { "email" => application.email }
      )
      true
    end
  end

  def advance_from(step, form)
    case step
    when "cycle_notice"
      form.cycle_continue == "yes" ? "reason" : "stop_cycle"
    when "reason"
      store_answer("reason", form.reason)
      case form.reason
      when VolunteerVettingForm::REASON_BECOME_RANGER then "age"
      when VolunteerVettingForm::REASON_TRAINING_ONLY then "stop_training"
      when VolunteerVettingForm::REASON_RETURNING_RANGER then "stop_returning"
      end
    when "age"
      store_answer("over_18", form.over_18)
      form.over_18 == "yes" ? "attended" : "stop_age"
    when "attended"
      store_answer("attended", form.attended)
      form.attended == "yes" ? "years" : "stop_attended"
    when "years"
      store_answer("years", form.years)
      "email"
    end
  end

  # Ensures a visitor cannot skip ahead to a later vetting question or Part 2
  # without qualifying answers to every earlier question.
  def missing_prerequisite_for(step, answers, form)
    return nil unless (%w[age attended years email] + EMAIL_SESSION_STEPS).include?(step)

    return "reason" unless answers["reason"] == VolunteerVettingForm::REASON_BECOME_RANGER
    return nil if step == "age"

    return "age" unless answers["over_18"] == "yes"
    return nil if step == "attended"

    return "attended" unless answers["attended"] == "yes"
    return nil if step == "years"

    years = Array(answers["years"]).map(&:to_i)
    return "years" unless years.intersect?(form.offered_qualifying_years)
    return nil if step == "email"

    return "email" unless EmailAddresses.sendable?(answers["email"])

    nil
  end
end
