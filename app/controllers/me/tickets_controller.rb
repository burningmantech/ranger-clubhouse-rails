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

  # Choices accepted by PATCH /me/tickets/lsd.
  LSD_CHOICES = {
    "both" => [AccessDocument::LSD, AccessDocument::VEHICLE_PASS_LSD],
    "ticket" => [AccessDocument::LSD],
    "pass" => [AccessDocument::VEHICLE_PASS_LSD],
    "none" => []
  }.freeze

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
    changed = []

    AccessDocument.transaction do
      changed = AccessDocumentStatusChange.new(
        person_id: current_user.id,
        document: document,
        status: status
      ).call
      set_delivery_for_all(method) if method && status == AccessDocument::CLAIMED
    end

    redirect_after_write notice: status_notice(document, status, changed)
  rescue AccessDocumentStatusChange::InvalidTransition => e
    redirect_after_write alert: e.message
  end

  # Bank every qualified or claimed regular ticket in one transaction.
  def bank_tickets
    all_tickets = AccessDocument.where(person_id: current_user.id,
                                       type: AccessDocument::REGULAR_TICKET_TYPES,
                                       status: AccessDocument::CURRENT_STATUSES)
                                .order(:id)
                                .to_a
    tickets = all_tickets.select { |t| [AccessDocument::QUALIFIED, AccessDocument::CLAIMED].include?(t.status) }

    if tickets.empty? && all_tickets.any? { |t| t.status == AccessDocument::SUBMITTED }
      raise AccessDocumentStatusChange::InvalidTransition,
            "This document has already been sent to Burning Man Ticketing and cannot be changed."
    end

    changed = []
    AccessDocument.transaction do
      tickets.each do |ticket|
        changed.concat(AccessDocumentStatusChange.new(
          person_id: current_user.id,
          document: ticket,
          status: AccessDocument::BANKED
        ).call)
      end
    end

    lead = (all_tickets.size > 1) ? "All tickets banked." : "Ticket banked."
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
               claim_and_set_delivery(document_id, method) ? "Gift Ticket claimed." : "Delivery saved."
             else
               set_delivery_for_all(method)
               "Delivery saved."
             end

    redirect_after_write notice:
  rescue AccessDocumentStatusChange::InvalidTransition => e
    redirect_after_write alert: e.message
  end

  # Create/claim/cancel the member's Significant Other SAP passes.
  def update_sap_so
    max = @ticketing_info.sap_so_max

    AccessDocument.transaction do
      Array(params[:names]).first(10).each { |row| apply_sap_so_row(row, max) }
    end

    redirect_after_write notice: "SAPs for significant others saved."
  rescue AccessDocumentStatusChange::InvalidTransition => e
    redirect_after_write alert: e.message
  end

  # Bank or claim all of the member's earned (non-allocated) provisions at once.
  def update_provisions
    status = provision_status_param

    if Provision.have_allocated?(current_user.id)
      raise AccessDocumentStatusChange::InvalidTransition,
            "You have allocated provisions. Earned provisions cannot be adjusted."
    end

    rows = Provision.retrieve_earned(current_user.id).to_a
    if rows.empty?
      raise AccessDocumentStatusChange::InvalidTransition, "You have no earned provisions."
    end

    Provision.transaction do
      rows.each do |row|
        row.status = status
        row.consumed_year = Current.year if status == Provision::CLAIMED
        row.audit_reason = "provisions #{status}"
        row.save!(validate: false)
      end
    end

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
    desired_types = LSD_CHOICES.fetch(choice)

    items = load_lsd_items(status: AccessDocument::AVAILABLE_STATUSES)
    raise AccessDocumentStatusChange::InvalidTransition, "You have no LSD items to claim." if items.empty?

    unless desired_types.all? { |type| items.any? { |ad| ad.type == type } }
      raise AccessDocumentStatusChange::InvalidTransition, "You do not have that LSD item available."
    end

    existing_delivery = items.find { |ad| ad.is_using? && !ad.delivery_none? }&.delivery_method

    AccessDocument.transaction do
      items.each do |ad|
        if desired_types.include?(ad.type)
          next if ad.is_using?

          AccessDocumentStatusChange.new(
            person_id: current_user.id,
            document: ad,
            status: AccessDocument::CLAIMED
          ).call
          if existing_delivery
            ad.reload
            set_delivery(ad, existing_delivery)
          end
        elsif ad.is_using?
          AccessDocumentStatusChange.new(
            person_id: current_user.id,
            document: ad,
            status: AccessDocument::QUALIFIED
          ).call
        end
      end

      if choice == "none"
        person_event.ticketing_lsd_finished_at = Current.time
        person_event.save(validate: false)
      end
    end

    redirect_after_lsd_write notice: lsd_choice_notice(choice)
  rescue AccessDocumentStatusChange::InvalidTransition => e
    redirect_after_lsd_write alert: e.message
  end

  # Set the delivery method for claimed LSD items only.
  def update_lsd_delivery
    method = delivery_method_param
    items = load_lsd_items(status: AccessDocument::CLAIMED)

    if items.empty?
      raise AccessDocumentStatusChange::InvalidTransition, "Claim your LSD items first."
    end

    AccessDocument.transaction do
      items.each { |item| set_delivery(item, method) }
    end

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

  def load_lsd_items(status:)
    AccessDocument.where(person_id: current_user.id,
                         type: [AccessDocument::LSD, AccessDocument::VEHICLE_PASS_LSD],
                         status:)
                  .order(:id)
                  .to_a
  end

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

  # --- Delivery helpers ----------------------------------------------------

  def claim_and_set_delivery(document_id, method)
    document = AccessDocument.find_for_person(current_user.id, document_id)
    unless document.special_document?
      raise AccessDocumentStatusChange::InvalidTransition, "Access document is not a Special Type document."
    end

    was_qualified = document.is_qualified?

    AccessDocument.transaction do
      AccessDocumentStatusChange.new(
        person_id: current_user.id,
        document: document,
        status: AccessDocument::CLAIMED
      ).call
      # .call claims a freshly-loaded copy, so reload before setting delivery:
      # otherwise the stale in-memory "qualified" status makes the model's
      # set_delivery_method_by_type callback reset delivery_method to none.
      document.reload
      set_delivery(document, method)
    end

    was_qualified
  end

  def set_delivery_for_all(method)
    spt = AccessDocument.find_by(person_id: current_user.id,
                                 type: AccessDocument::SPT,
                                 status: AccessDocument::CLAIMED)
    unless spt
      if AccessDocument.exists?(person_id: current_user.id,
                                type: AccessDocument::STAFF_CREDENTIAL,
                                status: AccessDocument::CLAIMED)
        raise AccessDocumentStatusChange::InvalidTransition, "A Staff Credential is always picked up at Will Call."
      end

      raise AccessDocumentStatusChange::InvalidTransition, "Claim your Special Price Ticket first."
    end

    vps = AccessDocument.where(person_id: current_user.id,
                               type: AccessDocument::VEHICLE_PASS_SP,
                               status: AccessDocument::CLAIMED).to_a

    AccessDocument.transaction do
      set_delivery(spt, method)
      vps.each { |vp| set_delivery(vp, method) }
    end
  end

  def set_delivery(document, method)
    document.delivery_method = method
    document.audit_reason = "Delivery update"
    document.save!(validate: false)
  end

  # --- SO SAP helpers ------------------------------------------------------

  def apply_sap_so_row(row, max)
    name = row[:name].to_s.strip
    id = row[:id]

    if id == "new"
      # The page always submits every slot; an empty new slot is just unused.
      create_sap_so(name, max) if name.present?
    else
      update_existing_sap_so(id, name)
    end
  end

  def create_sap_so(name, max)
    require_early_entry_for_sap_so!

    if AccessDocument.so_sap_count(current_user.id) >= max
      raise AccessDocumentStatusChange::InvalidTransition,
            "New pass would exceed the limit of #{max} allowed SO SAP passes."
    end

    AccessDocument.create_so_sap(current_user.id, Current.year, name)
  end

  def update_existing_sap_so(id, name)
    sap = AccessDocument.find_for_person(current_user.id, id)
    # Only SO SAP rows go through this path. Guard the type so a member cannot
    # POST another of their own document ids (ticket, VP, gift) and force a
    # status change that bypasses the AccessDocumentStatusChange state machine.
    unless sap.type == AccessDocument::SAPSO
      raise AccessDocumentStatusChange::InvalidTransition, "Not a Significant Other SAP document."
    end

    unless [AccessDocument::QUALIFIED, AccessDocument::CLAIMED].include?(sap.status)
      raise AccessDocumentStatusChange::InvalidTransition, "That pass can no longer be changed."
    end

    if name.blank?
      sap.status = AccessDocument::CANCELLED
    else
      require_early_entry_for_sap_so!
      sap.status = AccessDocument::CLAIMED
      sap.name = name
      if sap.access_date.blank? && !sap.access_any_time
        sap.access_date = @ticketing_info.sap_so_default_date
      end
    end

    sap.audit_reason = "SO SAP update"
    sap.save!(validate: false)
  end

  def require_early_entry_for_sap_so!
    return if AccessDocument.early_entry?(current_user.id)

    raise AccessDocumentStatusChange::InvalidTransition,
          "Claim your Setup Access Pass or Staff Credential first. SAPs for significant others need yours."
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
    unless LSD_CHOICES.key?(choice)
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
