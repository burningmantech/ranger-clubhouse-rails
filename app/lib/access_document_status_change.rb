# frozen_string_literal: true

# Applies a status change to a single access document owned by a person,
# enforcing the ticketing claim rules within one transaction:
# - Submitted documents are read for context and never changed.
# - Only one regular ticket (SPT or Staff Credential) can be used each year;
#   claiming one banks the others, and is refused if another is already submitted.
# - A Special Price Vehicle Pass requires a claimed or submitted SPT and takes
#   its delivery method; a Gift Vehicle Pass requires a claimed or submitted
#   Staff Credential (and is stored as Will Call by AccessDocument).
# - LSD tickets and LSD vehicle passes can each be claimed or released on their
#   own, and cannot be banked.
# - Changing a regular ticket releases any claimed SP or Gift Vehicle Pass whose
#   matching ticket is no longer claimed or submitted (leaving `declined` false
#   so the member is asked again).
# - Releasing or declining a releasable document (SAP, Vehicle Pass, Gift
#   Ticket, or LSD item) sets `declined = true` while qualified; claiming it
#   clears `declined` via AccessDocument.
# - SO SAPs cannot be claimed here; they are claimed through the names form.
# - Changing a regular ticket or SAP cancels claimed SO SAPs when the change
#   removes the person's own early entry.
#
# Usage:
#   AccessDocumentStatusChange.new(person_id:, document:, status:).call
class AccessDocumentStatusChange
  # Raised when the requested status change is not permitted for the document.
  class InvalidTransition < StandardError; end

  TICKET_FOR_PASS = {
    AccessDocument::VEHICLE_PASS_SP => AccessDocument::SPT,
    AccessDocument::VEHICLE_PASS_GIFT => AccessDocument::STAFF_CREDENTIAL
  }.freeze

  CLAIM_PASS_ERRORS = {
    AccessDocument::VEHICLE_PASS_SP => "Claim your Special Price Ticket first. This Vehicle Pass goes with it.",
    AccessDocument::VEHICLE_PASS_GIFT => "Claim your Staff Credential first. This Vehicle Pass goes with it."
  }.freeze

  RELEASABLE_TYPES = [
    AccessDocument::SAP,
    AccessDocument::VEHICLE_PASS_GIFT,
    AccessDocument::VEHICLE_PASS_SP,
    AccessDocument::GIFT,
    AccessDocument::LSD,
    AccessDocument::VEHICLE_PASS_LSD
  ].freeze

  EARLY_ENTRY_TYPES = [
    AccessDocument::STAFF_CREDENTIAL,
    AccessDocument::SAP
  ].freeze

  # @param person_id [Integer] owner of the document
  # @param document [AccessDocument] the document whose status is changing
  # @param status [String] the requested status
  def initialize(person_id:, document:, status:)
    @person_id = person_id
    @document = document
    @status = status
    @changed = []
  end

  # Apply the change within a transaction.
  #
  # @return [Array<AccessDocument>] the other documents whose status changed
  # @raise [InvalidTransition]
  def call
    rows = load_rows
    ad = rows.find { |row| row.id == @document.id }
    raise InvalidTransition, "Document not found" unless ad

    @changed = []
    AccessDocument.transaction do
      apply(ad, rows)
    end

    @changed
  end

  private

  def load_rows
    AccessDocument
      .where(person_id: @person_id, status: AccessDocument::CURRENT_STATUSES)
      .order(:id)
      .to_a
  end

  def apply(ad, rows)
    if ad.status == AccessDocument::SUBMITTED
      raise InvalidTransition, "This document has already been sent to Burning Man Ticketing and cannot be changed."
    end

    had_early_entry = early_entry?(rows)

    case @status
    when AccessDocument::BANKED
      validate_banked(ad)
    when AccessDocument::CLAIMED
      apply_claimed(ad, rows)
    when AccessDocument::QUALIFIED
      validate_qualified(ad)
      ad.declined = true
    else
      raise InvalidTransition, "Unknown status action"
    end

    status_changed = ad.status != @status
    if status_changed || ad.changed?
      ad.status = @status
      ad.audit_reason = (!status_changed && ad.declined_changed?) ? "declined" : "status changed to #{@status}"
      ad.save!(validate: false)
    end

    reconcile_dependents(ad, rows, had_early_entry, status_changed:)
  end

  # Only regular tickets (SPT / Staff Credential) in an active status may be banked.
  def validate_banked(ad)
    return if ad.regular_ticket? && AccessDocument::ACTIVE_STATUSES.include?(ad.status)

    raise InvalidTransition, "Illegal type and status combination"
  end

  def apply_claimed(ad, rows)
    if ad.type == AccessDocument::SAPSO
      raise InvalidTransition, "SAPs for significant others are claimed on the Setup Access Passes step."
    end

    unless AccessDocument::ACTIVE_STATUSES.include?(ad.status)
      raise InvalidTransition, "Document is not banked, claimed, or qualified"
    end

    if ad.regular_ticket?
      if rows.any? { |row| row.id != ad.id && row.regular_ticket? && row.status == AccessDocument::SUBMITTED }
        raise InvalidTransition,
              "Your other ticket has already been sent to Burning Man Ticketing. Only one can be used each year."
      end

      bank_other_tickets(ad, rows)
    elsif (ticket_type = TICKET_FOR_PASS[ad.type])
      ticket = rows.find { |row| row.type == ticket_type && row.is_using? }
      raise InvalidTransition, CLAIM_PASS_ERRORS.fetch(ad.type) unless ticket

      release_other_vehicle_passes(ad, rows)
      ad.delivery_method = ticket.delivery_method if ad.type == AccessDocument::VEHICLE_PASS_SP
    end
  end

  # A claimed regular ticket banks the person's other SPT / Staff Credential tickets.
  def bank_other_tickets(ad, rows)
    rows.each do |ticket|
      next if ticket.id == ad.id
      next unless ticket.regular_ticket? && AccessDocument::AVAILABLE_STATUSES.include?(ticket.status) &&
                  ticket.status != AccessDocument::SUBMITTED

      ticket.status = AccessDocument::BANKED
      ticket.audit_reason = "other ticket claimed"
      ticket.save!(validate: false)
      @changed << ticket
    end
  end

  # Claiming a vehicle pass releases the person's other claimed vehicle passes.
  def release_other_vehicle_passes(ad, rows)
    rows.each do |pass|
      next if pass.id == ad.id
      next unless TICKET_FOR_PASS.key?(pass.type) && pass.status == AccessDocument::CLAIMED

      release_pass(pass, "other vehicle pass claimed")
    end
  end

  def validate_qualified(ad)
    unless RELEASABLE_TYPES.include?(ad.type)
      raise InvalidTransition, "Only a SAP, Vehicle Pass, Gift Ticket, or LSD item can be released."
    end

    return if [AccessDocument::CLAIMED, AccessDocument::QUALIFIED].include?(ad.status)

    raise InvalidTransition, "Document is not claimed."
  end

  def reconcile_dependents(ad, rows, had_early_entry, status_changed: true)
    return unless ad.regular_ticket? || ad.type == AccessDocument::SAP

    if ad.regular_ticket?
      rows.each do |pass|
        next unless pass.status == AccessDocument::CLAIMED

        ticket_type = TICKET_FOR_PASS[pass.type]
        next unless ticket_type

        matching = rows.find { |row| row.type == ticket_type && row.is_using? }
        if matching.nil?
          release_pass(pass, "its ticket is no longer claimed")
        elsif status_changed && pass.type == AccessDocument::VEHICLE_PASS_SP && pass.delivery_method != matching.delivery_method
          pass.delivery_method = matching.delivery_method
          pass.audit_reason = "delivery synced with claimed ticket"
          pass.save!(validate: false)
        end
      end
    end

    return unless had_early_entry && !early_entry?(rows)

    rows.each do |row|
      next unless row.type == AccessDocument::SAPSO && row.status == AccessDocument::CLAIMED

      row.status = AccessDocument::CANCELLED
      row.audit_reason = "own early entry was released"
      row.save!(validate: false)
      @changed << row
    end
  end

  def early_entry?(rows)
    rows.any? { |row| EARLY_ENTRY_TYPES.include?(row.type) && row.is_using? }
  end

  def release_pass(pass, reason)
    pass.status = AccessDocument::QUALIFIED
    pass.audit_reason = reason
    pass.save!(validate: false)
    @changed << pass
  end
end
