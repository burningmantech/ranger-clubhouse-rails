# frozen_string_literal: true

# The member's own Tickets & Stuff writes (/me/tickets): claim, bank and release
# documents, delivery, SO SAP names, earned provisions and the LSD order.
# Every refusal raises AccessDocumentStatusChange::InvalidTransition with the
# sentence the member reads. The read side is TicketAndProvisionsPackage,
# TicketSteps, LsdSteps and TicketOrder.
class TicketChoices
  # Choices accepted by PATCH /me/tickets/lsd.
  LSD_CHOICES = {
    "both" => [AccessDocument::LSD, AccessDocument::VEHICLE_PASS_LSD],
    "ticket" => [AccessDocument::LSD],
    "pass" => [AccessDocument::VEHICLE_PASS_LSD],
    "none" => []
  }.freeze

  # @param person_id [Integer] the member making the choices
  # @param ticketing_info [TicketingInfo] the SO SAP limit and default date
  def initialize(person_id, ticketing_info)
    @person_id = person_id
    @ticketing_info = ticketing_info
  end

  # Change one document's status; claiming with a delivery method also sets the
  # delivery of the claimed SPT and its Vehicle Passes.
  #
  # @return [Array<AccessDocument>] the documents the state machine changed
  def change_status(document, status, delivery_method)
    changed = []

    AccessDocument.transaction do
      changed = AccessDocumentStatusChange.new(
        person_id: @person_id,
        document:,
        status:
      ).call
      set_delivery_for_all(delivery_method) if delivery_method && status == AccessDocument::CLAIMED
    end

    changed
  end

  # Bank every qualified or claimed regular ticket in one transaction.
  #
  # @return [Array(Integer, Array<AccessDocument>)] the count of current regular tickets, and the changed documents
  def bank_tickets
    all_tickets = AccessDocument.where(person_id: @person_id,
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
          person_id: @person_id,
          document: ticket,
          status: AccessDocument::BANKED
        ).call)
      end
    end

    [all_tickets.size, changed]
  end

  # Claim one gift/special document and set its delivery method.
  #
  # @return [Boolean] whether the document was qualified, i.e. newly claimed
  def claim_and_set_delivery(document_id, method)
    document = AccessDocument.find_for_person(@person_id, document_id)
    unless document.special_document?
      raise AccessDocumentStatusChange::InvalidTransition, "Access document is not a Special Type document."
    end

    was_qualified = document.is_qualified?

    AccessDocument.transaction do
      AccessDocumentStatusChange.new(
        person_id: @person_id,
        document:,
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

  # Set the delivery method for the claimed SPT and its claimed SP Vehicle Passes.
  def set_delivery_for_all(method)
    spt = AccessDocument.find_by(person_id: @person_id,
                                 type: AccessDocument::SPT,
                                 status: AccessDocument::CLAIMED)
    unless spt
      if AccessDocument.exists?(person_id: @person_id,
                                type: AccessDocument::STAFF_CREDENTIAL,
                                status: AccessDocument::CLAIMED)
        raise AccessDocumentStatusChange::InvalidTransition, "A Staff Credential is always picked up at Will Call."
      end

      raise AccessDocumentStatusChange::InvalidTransition, "Claim your Special Price Ticket first."
    end

    vps = AccessDocument.where(person_id: @person_id,
                               type: AccessDocument::VEHICLE_PASS_SP,
                               status: AccessDocument::CLAIMED).to_a

    AccessDocument.transaction do
      set_delivery(spt, method)
      vps.each { |vp| set_delivery(vp, method) }
    end
  end

  # Create, claim, rename or cancel the member's Significant Other SAPs.
  #
  # @param rows [Array<Hash>] one { id:, name: } per form slot; id is "new" for an empty slot
  def update_sap_so(rows)
    max = @ticketing_info.sap_so_max

    AccessDocument.transaction do
      rows.each { |row| apply_sap_so_row(row, max) }
    end
  end

  # Bank or claim all of the member's earned (non-allocated) provisions at once.
  def update_provisions(status)
    if Provision.have_allocated?(@person_id)
      raise AccessDocumentStatusChange::InvalidTransition,
            "You have allocated provisions. Earned provisions cannot be adjusted."
    end

    rows = Provision.retrieve_earned(@person_id).to_a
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
  end

  # Claim or release all LSD items according to choice: both | ticket | pass | none.
  # Choosing none also stamps the LSD order finished on person_event.
  def update_lsd(choice, person_event)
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
            person_id: @person_id,
            document: ad,
            status: AccessDocument::CLAIMED
          ).call
          if existing_delivery
            ad.reload
            set_delivery(ad, existing_delivery)
          end
        elsif ad.is_using?
          AccessDocumentStatusChange.new(
            person_id: @person_id,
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
  end

  # Set the delivery method for claimed LSD items only.
  def update_lsd_delivery(method)
    items = load_lsd_items(status: AccessDocument::CLAIMED)

    if items.empty?
      raise AccessDocumentStatusChange::InvalidTransition, "Claim your LSD items first."
    end

    AccessDocument.transaction do
      items.each { |item| set_delivery(item, method) }
    end
  end

  private

  def load_lsd_items(status:)
    AccessDocument.where(person_id: @person_id,
                         type: [AccessDocument::LSD, AccessDocument::VEHICLE_PASS_LSD],
                         status:)
                  .order(:id)
                  .to_a
  end

  def set_delivery(document, method)
    document.delivery_method = method
    document.audit_reason = "Delivery update"
    document.save!(validate: false)
  end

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

    if AccessDocument.so_sap_count(@person_id) >= max
      raise AccessDocumentStatusChange::InvalidTransition,
            "New pass would exceed the limit of #{max} allowed SO SAP passes."
    end

    AccessDocument.create_so_sap(@person_id, Current.year, name)
  end

  def update_existing_sap_so(id, name)
    sap = AccessDocument.find_for_person(@person_id, id)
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
    return if AccessDocument.early_entry?(@person_id)

    raise AccessDocumentStatusChange::InvalidTransition,
          "Claim your Setup Access Pass or Staff Credential first. SAPs for significant others need yours."
  end
end
