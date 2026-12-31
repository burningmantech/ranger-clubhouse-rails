# frozen_string_literal: true

# Computes the Task Rail steps and current selection for /me/tickets from an
# already-built TicketOverviewPresenter. Runs no queries and writes nothing.
class TicketSteps
  Step = Data.define(:key, :title, :icon, :state, :status)

  STEPS = {
    ticket: ["Event Ticket", "ticket"],
    pass: ["Vehicle Pass", "car-side"],
    delivery: ["Delivery", "truck-fast"],
    early: ["Setup Access Passes", "passport"],
    provisions: ["Provisions", "utensils"],
    gift: ["Gift Ticket", "gift"]
  }.freeze

  KEYS = STEPS.keys.freeze

  DELIVERY_LABELS = {
    AccessDocument::DELIVERY_WILL_CALL => "Will Call Pickup",
    AccessDocument::DELIVERY_POSTAL => "USPS Standard Mail",
    AccessDocument::DELIVERY_PRIORITY => "USPS Priority Mail"
  }.freeze

  attr_reader :list, :current, :position, :following, :missing

  def initialize(presenter, selected: nil)
    @presenter = presenter
    @package = presenter.package
    @selected = parse_key(selected)

    @list = build_list
    @current = select_current
    @position = @list.index(@current) + 1
    @following = @list[@position..]&.find { |step| step.state != :later }
    @missing = @list.select { |step| step.state == :needed }
  end

  private

  def build_list
    items = [build_ticket_step]
    items << build_pass_step if regular_tickets.any? || any_vehicle_pass?
    items << build_delivery_step if regular_tickets.any?
    items << build_early_step
    items << build_provisions_step if @presenter.has_provisions? || @presenter.radio_grant_items.any?
    items << build_gift_step if @package.gift_items.any?
    items
  end

  def regular_tickets
    @regular_tickets ||= @package.access_documents.select(&:regular_ticket?)
  end

  def build_ticket_step
    ticket = @presenter.ticket
    if ticket&.status == AccessDocument::SUBMITTED
      step_for(:ticket, :done, "Sent to Burning Man Ticketing")
    elsif ticket
      label = @presenter.using_staff_credential? ? "Staff Credential claimed" : "Special Price Ticket claimed"
      step_for(:ticket, :done, label)
    elsif @presenter.all_tickets_banked?
      step_for(:ticket, :done, "Banked")
    elsif regular_tickets.empty?
      step_for(:ticket, :none, "None earned")
    else
      step_for(:ticket, :needed, "Claim or bank")
    end
  end

  def build_pass_step
    if @presenter.using_vehicle_pass?
      step_for(:pass, :done, "Claimed")
    elsif @presenter.ticket.nil?
      status = @presenter.all_tickets_banked? ? "Needs a claimed ticket" : "After your ticket"
      step_for(:pass, :later, status)
    elsif @presenter.vehicle_pass_doc.nil?
      step_for(:pass, :none, "None available")
    elsif @presenter.vehicle_pass_doc.declined?
      step_for(:pass, :done, "Not claimed")
    else
      step_for(:pass, :open, "Your choice")
    end
  end

  def build_delivery_step
    ticket = @presenter.ticket
    if @presenter.using_staff_credential?
      step_for(:delivery, :done, "Will Call, set for you")
    elsif ticket.nil?
      status = @presenter.all_tickets_banked? ? "Nothing to deliver" : "After your ticket"
      step_for(:delivery, :later, status)
    elsif ticket.delivery_none?
      step_for(:delivery, :needed, "Choose how")
    else
      step_for(:delivery, :done, DELIVERY_LABELS.fetch(ticket.delivery_method, ticket.delivery_method_label))
    end
  end

  def build_early_step
    if @presenter.using_sap?
      unclaimed_so = @presenter.sap_so_records.count(&:is_qualified?)
      if unclaimed_so.positive?
        return step_for(:early, :open, "#{unclaimed_so} #{"other".pluralize(unclaimed_so)} not claimed")
      end

      base = @presenter.using_staff_credential? ? "Included for you" : "Yours"
      so_count = @presenter.sap_so_list.size
      suffix = so_count.positive? ? " + #{so_count} #{"other".pluralize(so_count)}" : ""
      step_for(:early, :done, "#{base}#{suffix}")
    elsif sap_doc&.is_qualified?
      if sap_doc.declined?
        step_for(:early, :done, "Not claimed")
      else
        step_for(:early, :open, "Your choice")
      end
    elsif qualified_staff_credential? && sap_doc.nil?
      step_for(:early, :later, "After your ticket")
    else
      step_for(:early, :none, "None on file")
    end
  end

  def build_provisions_step
    if !@presenter.has_provisions? || !@package.provisions_bankable
      step_for(:provisions, :done, "Set for this event")
    elsif @package.provisions_banked
      step_for(:provisions, :done, "Banked")
    elsif @package.provision_records.none? { |p| p.bankable? && p.status == Provision::AVAILABLE }
      step_for(:provisions, :done, "Using this year")
    else
      step_for(:provisions, :open, "Use or bank")
    end
  end

  def build_gift_step
    if @package.gift_items.any? { |gift| gift.is_qualified? && !gift.declined? }
      step_for(:gift, :open, "Your choice")
    elsif @package.gift_items.any?(&:is_using?)
      step_for(:gift, :done, "Claimed")
    else
      step_for(:gift, :done, "Not claimed")
    end
  end

  def select_current
    if @selected && (found = @list.find { |step| step.key == @selected })
      return found
    end

    @list.find { |step| %i[needed open].include?(step.state) } || @list.first
  end

  def any_vehicle_pass?
    @package.access_documents.any? do |ad|
      [AccessDocument::VEHICLE_PASS_SP, AccessDocument::VEHICLE_PASS_GIFT].include?(ad.type) && ad.available?
    end
  end

  def sap_doc
    @sap_doc ||= @package.access_documents.find { |ad| ad.type == AccessDocument::SAP }
  end

  def qualified_staff_credential?
    regular_tickets.any? { |ad| ad.staff_credential? && ad.is_qualified? }
  end

  def step_for(key, state, status)
    title, icon = self.class::STEPS.fetch(key)
    Step.new(key:, title:, icon:, state:, status:)
  end

  def parse_key(value)
    key = value.to_sym if value.is_a?(String) || value.is_a?(Symbol)
    key if self.class::KEYS.include?(key)
  end
end
