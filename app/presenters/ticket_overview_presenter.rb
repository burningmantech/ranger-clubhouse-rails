# frozen_string_literal: true

class TicketOverviewPresenter
  attr_reader :package, :ticketing_info

  ProvisionItem = Data.define(:icon, :label, :expires_on)

  def initialize(package, ticketing_info)
    @package = package
    @ticketing_info = ticketing_info
  end

  # The claimed ticket (if any)
  def ticket
    @ticket ||= package.access_documents.find { |ad| ad.regular_ticket? && ad.is_using? }
  end

  # Is using a Staff Credential
  def using_staff_credential?
    ticket&.staff_credential?
  end

  # Is using a Special-Priced Ticket (not Staff Credential)
  def using_special_priced_ticket?
    ticket.present? && !ticket.staff_credential?
  end

  # All tickets are banked
  def all_tickets_banked?
    tickets = package.access_documents.select(&:regular_ticket?)
    tickets.present? && tickets.all?(&:is_banked?)
  end

  # The Vehicle Pass document the member is actually using (claimed/submitted).
  def vehicle_pass
    @vehicle_pass ||= package.access_documents.find(&:using_vehicle_pass?)
  end

  # VP is claimed
  def using_vehicle_pass?
    vehicle_pass.present?
  end

  # An available (qualified/claimed/submitted) Vehicle Pass document matching
  # the ticket in use (SP pass with SPT, Gift pass with Staff Credential), or
  # nil when no ticket is in use.
  def vehicle_pass_doc
    @vehicle_pass_doc ||= begin
      return nil unless ticket

      pass_type = using_staff_credential? ? AccessDocument::VEHICLE_PASS_GIFT : AccessDocument::VEHICLE_PASS_SP
      package.access_documents.find { |ad| ad.type == pass_type && ad.available? }
    end
  end

  # Delivery method
  def using_mail?
    ticket&.delivery_postal? || ticket&.delivery_priority?
  end

  def using_will_call?
    ticket&.delivery_will_call?
  end

  # The effective SAP (SC or actual SAP)
  def effective_sap
    return ticket if using_staff_credential?

    package.access_documents.find { |ad| ad.type == AccessDocument::SAP && ad.is_using? }
  end

  # Has a claimed SAP/SC
  def using_sap?
    effective_sap.present?
  end

  def using_gift_ticket?
    package.gift_items.any?(&:is_using?)
  end

  # Claimed or submitted SO SAPs
  def sap_so_list
    package.access_documents.select { |ad| ad.type == AccessDocument::SAPSO && ad.is_using? }
  end

  # Every SO SAP on file (qualified, claimed, or submitted), in package order
  def sap_so_records
    package.access_documents.select { |ad| ad.type == AccessDocument::SAPSO && ad.available? }
  end

  def event_radios
    package.provisions&.event_radios || 0
  end

  # Provision items for display, with each item's expiry date (nil when allocated).
  def provision_items
    provisions = package.provisions
    return [] unless provisions

    items = []
    items << ProvisionItem.new(icon: "utensils", label: provisions.meals.title, expires_on: provisions.meals_expire) if provisions.have_meals
    items << ProvisionItem.new(icon: "shower", label: "Wet Spot Access", expires_on: provisions.showers_expire) if provisions.showers
    if provisions.event_radios.positive?
      label = (provisions.event_radios > 1) ? "#{provisions.event_radios} Event Radios" : "Event Radio"
      items << ProvisionItem.new(icon: "walkie-talkie", label:, expires_on: provisions.event_radio_expire)
    end

    items
  end

  # Does the user have provisions that need explanation?
  def has_provisions?
    provision_items.any?
  end

  def provisions_expiring_this_year
    provision_items.select { |item| item.expires_on.present? && item.expires_on.year <= Current.year }
  end

  # The shift radio and specialized radio grants. Kept out of provision_items,
  # which is what gets claimed and banked: these are good for this event only.
  def radio_grant_items
    @radio_grant_items ||= build_radio_grant_items
  end

  # Ranger order is finished only when confirmed AND nothing is missing.
  def finished?
    package.finished_at.present? && TicketSteps.new(self).missing.empty?
  end

  # LSD order is finished only when confirmed AND nothing is missing.
  def lsd_finished?
    package.lsd_finished_at.present? && LsdSteps.new(self).missing.empty?
  end

  # Does anybody in the member's group have a specific entry date to observe?
  def has_entry_dates?
    [effective_sap, *sap_so_list].compact.any? { |doc| !doc.access_any_time && doc.access_date.present? }
  end

  private

  def build_radio_grant_items
    items = []
    shift_label = Provision::TYPE_LABELS.fetch(Provision::RADIO_SHIFT)
    count = package.shift_radios
    if count.positive?
      items << ProvisionItem.new(
        icon: "walkie-talkie",
        label: count > 1 ? "#{count} #{shift_label.pluralize}" : shift_label,
        expires_on: nil
      )
    end
    group_label = Provision::TYPE_LABELS.fetch(Provision::RADIO_GROUP)
    package.radio_groups.each do |group|
      items << ProvisionItem.new(icon: "tower-broadcast", label: "#{group_label}: #{group.title}", expires_on: nil)
    end
    items
  end
end
