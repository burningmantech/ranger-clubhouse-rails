# frozen_string_literal: true

# Tickets & Provisions self-service ("Where's My Ticket") for /me/tickets.
#
# The hub (#index) is always reachable by eligible members; the LSD order,
# summary page, and write actions are only reachable when the ticketing window
# is open, the member is not an applicant, and the member has linked their
# Burner Profile (BPGUID).
class Me::TicketsController < ApplicationController
  layout "me"

  # Auditors have no ticket package; past-prospectives are no longer eligible.
  authorize_status except: [Person::AUDITOR, Person::PAST_PROSPECTIVE]

  # Actions that render a page and therefore need the package + ticketing info.
  RENDER_ACTIONS = %i[index summary lsd].freeze
  WRITE_ACTIONS = %i[
    update_status bank_tickets update_delivery update_sap_so update_provisions finish
    update_lsd update_lsd_delivery finish_lsd
  ].freeze

  # Delivery methods a member is allowed to choose.
  DELIVERY_METHODS = [
    AccessDocument::DELIVERY_WILL_CALL,
    AccessDocument::DELIVERY_POSTAL,
    AccessDocument::DELIVERY_PRIORITY
  ].freeze

  # Statuses a member is allowed to request for one of their documents.
  STATUS_CHANGES = [
    AccessDocument::BANKED,
    AccessDocument::CLAIMED,
    AccessDocument::QUALIFIED
  ].freeze

  # Provision statuses a member is allowed to request for their earned provisions.
  PROVISION_STATUSES = [Provision::BANKED, Provision::CLAIMED].freeze

  NOTICE_NAMES = {
    AccessDocument::VEHICLE_PASS_SP => "Vehicle Pass",
    AccessDocument::VEHICLE_PASS_GIFT => "Vehicle Pass",
    AccessDocument::SAP => "Setup Access Pass"
  }.freeze

  STATUS_VERBS = {
    AccessDocument::CLAIMED => "claimed",
    AccessDocument::BANKED => "banked",
    AccessDocument::QUALIFIED => "released"
  }.freeze

  before_action :set_ticketing_info
  before_action :require_ticketing_access, except: :index
  before_action :stamp_started, only: WRITE_ACTIONS
  before_action :build_package, only: RENDER_ACTIONS

  # --- Pages ---------------------------------------------------------------

  def index
    @missing_bpguid = missing_bpguid?
    person_event.ticketing_last_visited_at = Current.time
    person_event.save(validate: false)

    return unless ticketing_accessible?

    if params[:step].blank? && @presenter.finished?
      flash.keep
      redirect_to me_tickets_summary_path
      return
    end

    @ticket_steps = TicketSteps.new(@presenter, selected: params[:step])
    @ticket_order = TicketOrder.new(@presenter)
  end

  def summary
    @ticket_steps = TicketSteps.new(@presenter)
    @ticket_order = TicketOrder.new(@presenter)
    return if @ticket_package.lsd_items.empty?

    @lsd_steps = LsdSteps.new(@presenter)
    @lsd_order = TicketOrder.lsd(@presenter)
  end

  def lsd
    if @ticket_package.lsd_items.empty?
      redirect_to me_tickets_path
      return
    end

    @lsd_steps = LsdSteps.new(@presenter, selected: params[:step])
    @lsd_order = TicketOrder.lsd(@presenter)
  end

  # --- Ranger write actions ------------------------------------------------

  # Change the status (claim / bank / release) of a single document. Claiming
  # may carry a delivery_method so the member picks delivery in the same click.
  def update_status
    document = AccessDocument.find_for_person(current_user.id, params[:id])
    status = status_param
    method = params[:delivery_method].present? ? delivery_method_param : nil
    changed = ticket_choices.change_status(document, status, method)

    redirect_after_write notice: status_notice(document, status, changed)
  rescue AccessDocumentStatusChange::InvalidTransition => e
    redirect_after_write alert: e.message
  end

  # Bank every qualified or claimed regular ticket in one transaction.
  def bank_tickets
    ticket_count, changed = ticket_choices.bank_tickets

    lead = (ticket_count > 1) ? "All tickets banked." : "Ticket banked."
    redirect_after_write notice: compose_notice(lead, changed.uniq(&:id))
  rescue AccessDocumentStatusChange::InvalidTransition => e
    redirect_after_write alert: e.message
  end

  # Set the delivery method for the claimed SPT and its claimed SP Vehicle Pass,
  # or claim-and-set for a single gift/special document.
  def update_delivery
    method = delivery_method_param
    document_id = params[:document_id]

    notice = if document_id.present?
               ticket_choices.claim_and_set_delivery(document_id, method) ? "Gift Ticket claimed." : "Delivery saved."
             else
               ticket_choices.set_delivery_for_all(method)
               "Delivery saved."
             end

    redirect_after_write notice:
  rescue AccessDocumentStatusChange::InvalidTransition => e
    redirect_after_write alert: e.message
  end

  # Create/claim/cancel the member's Significant Other SAP passes.
  def update_sap_so
    # Rows the form sends are hashes; a bare names[]=x is dropped, not raised on.
    rows = Array(params[:names]).grep(ActionController::Parameters).first(10).map { |row| { id: row[:id], name: row[:name] } }
    ticket_choices.update_sap_so(rows)

    redirect_after_write notice: "SAPs for significant others saved."
  rescue AccessDocumentStatusChange::InvalidTransition => e
    redirect_after_write alert: e.message
  end

  # Bank or claim all of the member's earned (non-allocated) provisions at once.
  def update_provisions
    status = provision_status_param
    ticket_choices.update_provisions(status)

    notice = (status == Provision::BANKED) ? "Provisions banked." : "Provisions claimed."
    redirect_after_write notice:
  rescue AccessDocumentStatusChange::InvalidTransition => e
    redirect_after_write alert: e.message
  end

  # Mark the member's Ranger ticketing order as finished and go to the summary.
  def finish
    build_package
    return if redirect_if_missing(TicketSteps.new(@presenter)) { |step| me_tickets_path(step:) }

    if @presenter.has_entry_dates? && !ActiveModel::Type::Boolean.new.cast(params[:confirm_entry_dates])
      redirect_to me_tickets_summary_path, alert: "Check the box about entry dates first."
      return
    end

    person_event.ticketing_finished_at = Current.time
    person_event.save(validate: false)

    redirect_to me_tickets_summary_path, notice: "Ticketing choices recorded."
  end

  # --- LSD write actions ---------------------------------------------------

  # Claim or release all LSD items according to choice: both | ticket | pass | none.
  def update_lsd
    choice = lsd_choice_param
    ticket_choices.update_lsd(choice, person_event)

    redirect_after_lsd_write notice: lsd_choice_notice(choice)
  rescue AccessDocumentStatusChange::InvalidTransition => e
    redirect_after_lsd_write alert: e.message
  end

  # Set the delivery method for claimed LSD items only.
  def update_lsd_delivery
    method = delivery_method_param
    ticket_choices.update_lsd_delivery(method)

    redirect_after_lsd_write notice: "Delivery saved."
  rescue AccessDocumentStatusChange::InvalidTransition => e
    redirect_after_lsd_write alert: e.message
  end

  # Mark the member's LSD order as finished and go to the summary.
  def finish_lsd
    build_package
    if @ticket_package.lsd_items.empty?
      redirect_to me_tickets_path
      return
    end

    return if redirect_if_missing(LsdSteps.new(@presenter)) { |step| me_tickets_lsd_path(step:) }

    person_event.ticketing_lsd_finished_at = Current.time
    person_event.save(validate: false)

    redirect_to me_tickets_summary_path, notice: "LSD choices recorded."
  end

  private

  # --- Redirect & notice helpers -------------------------------------------

  def redirect_if_missing(steps)
    return false if steps.missing.empty?

    redirect_to yield(steps.missing.first.key),
                alert: "Finish these first: #{steps.missing.map(&:title).join(", ")}."
    true
  end

  def redirect_after_write(**flash_options)
    step = params[:step].to_s
    if TicketSteps::KEYS.include?(step.to_sym)
      redirect_to me_tickets_path(step:), **flash_options
    else
      redirect_back_or_to me_tickets_path, **flash_options
    end
  end

  def redirect_after_lsd_write(**flash_options)
    step = params[:step].to_s
    if LsdSteps::KEYS.include?(step.to_sym)
      redirect_to me_tickets_lsd_path(step:), **flash_options
    else
      redirect_to me_tickets_lsd_path, **flash_options
    end
  end

  def lsd_choice_notice(choice)
    case choice
    when "both" then "LSD Ticket and Vehicle Pass claimed."
    when "ticket" then "LSD Ticket claimed."
    when "pass" then "LSD Vehicle Pass claimed."
    else "No LSD items claimed."
    end
  end

  def status_notice(document, status, changed)
    name = NOTICE_NAMES.fetch(document.type, document.type_label)
    lead = if status == AccessDocument::QUALIFIED && document.is_qualified?
             "No #{name} claimed."
           else
             "#{name} #{STATUS_VERBS.fetch(status, "updated")}."
           end
    compose_notice(lead, changed)
  end

  def compose_notice(lead, changed)
    parts = [lead]
    changed.each do |doc|
      if doc.regular_ticket? && doc.status == AccessDocument::BANKED
        parts << "Your #{doc.type_label} is banked."
      end
    end

    if changed.any? { |doc| AccessDocumentStatusChange::TICKET_FOR_PASS.key?(doc.type) && doc.status == AccessDocument::QUALIFIED }
      parts << "Your Vehicle Pass was released."
    end

    removed_sos = changed.select { |doc| doc.type == AccessDocument::SAPSO && doc.status == AccessDocument::CANCELLED }
    if removed_sos.any?
      names = removed_sos.filter_map { |doc| doc.name.presence }
      if names.any?
        noun = names.one? ? "SAP" : "SAPs"
        parts << "Your #{noun} for #{names.to_sentence} #{names.one? ? "was" : "were"} removed."
      else
        parts << "Your significant other SAPs were removed."
      end
    end

    parts.join(" ")
  end

  def ticket_choices
    @ticket_choices ||= TicketChoices.new(current_user.id, @ticketing_info)
  end

  # --- Whitelisting --------------------------------------------------------

  def delivery_method_param
    method = params[:delivery_method]
    unless DELIVERY_METHODS.include?(method)
      raise AccessDocumentStatusChange::InvalidTransition, "Invalid delivery method."
    end

    method
  end

  def status_param
    status = params[:status]
    unless STATUS_CHANGES.include?(status)
      raise AccessDocumentStatusChange::InvalidTransition, "Unknown status action."
    end

    status
  end

  def provision_status_param
    status = params[:status]
    unless PROVISION_STATUSES.include?(status)
      raise AccessDocumentStatusChange::InvalidTransition, "Invalid provision status."
    end

    status
  end

  def lsd_choice_param
    choice = params[:choice].to_s
    unless TicketChoices::LSD_CHOICES.key?(choice)
      raise AccessDocumentStatusChange::InvalidTransition, "Unknown LSD choice."
    end

    choice
  end

  # --- Access / session bookkeeping ---------------------------------------

  def set_ticketing_info
    @ticketing_info = TicketingInfo.new
  end

  def build_package
    @ticket_package = TicketAndProvisionsPackage.new(current_user.id)
    @presenter = TicketOverviewPresenter.new(@ticket_package, @ticketing_info)
  end

  # Summary, LSD, and writes are gated on an open window, a non-applicant, and a
  # linked Burner Profile. Otherwise the member is sent back to the hub.
  def require_ticketing_access
    return if ticketing_accessible?

    redirect_to me_tickets_path
  end

  def ticketing_accessible?
    !missing_bpguid? &&
      @ticketing_info.period == TicketingInfo::PERIOD_OPEN &&
      !current_user.is_applicant?
  end

  # Mirror of Milestones/MissingBpguid: a non-auditor without a linked Burner Profile.
  def missing_bpguid?
    current_user.missing_bpguid?
  end

  def stamp_started
    return if person_event.ticketing_started_at.present?

    person_event.ticketing_started_at = Current.time
    person_event.save(validate: false)
  end

  def person_event
    @person_event ||= PersonEvent.first_or_new_for_person_year(current_user.id, current_year)
  end
end
