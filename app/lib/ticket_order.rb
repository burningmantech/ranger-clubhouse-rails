# frozen_string_literal: true

# Builds a Ranger ticketing order or LSD order as itemized lines and a total
# from an already-built TicketOverviewPresenter. Runs no queries and writes
# nothing.
class TicketOrder
  Line = Data.define(:key, :name, :icon, :step, :delivery, :price, :document)

  DELIVERY_STAFF_CREDENTIAL = "Will Call at Staff Credentialing"
  DELIVERY_NOT_CHOSEN = "Delivery not chosen"

  attr_reader :lines, :total

  def self.lsd(presenter)
    new(presenter, lsd: true)
  end

  def initialize(presenter, lsd: false)
    @presenter = presenter
    @package = presenter.package
    @info = presenter.ticketing_info

    @lines = lsd ? build_lsd_lines : build_lines
    @total = @lines.any? { |line| line.price.nil? } ? nil : @lines.sum(&:price)
  end

  private

  def build_lines
    out = []
    append_ticket(out)
    append_vehicle_pass(out)
    append_mail(out)
    append_saps(out)
    append_gifts(out)
    out
  end

  def build_lsd_lines
    using = @package.lsd_items.select(&:is_using?)
    return [] if using.empty?

    out = []
    using.select { |ad| ad.type == AccessDocument::LSD }.each do |ad|
      out << Line.new(key: :"lsd_#{ad.id}", name: "LSD Ticket", icon: "ticket", step: :items,
                      delivery: delivery_words(ad), price: @info.lsd_cost, document: ad)
    end
    using.select { |ad| ad.type == AccessDocument::VEHICLE_PASS_LSD }.each do |ad|
      out << Line.new(key: :"lsd_vp_#{ad.id}", name: "LSD Vehicle Pass", icon: "car-side", step: :items,
                      delivery: delivery_words(ad), price: @info.lsd_vp_cost, document: ad)
    end

    mailed = using.find { |ad| ad.delivery_postal? || ad.delivery_priority? }
    if mailed
      price = mailed.delivery_postal? ? @info.mail_standard_price : @info.mail_priority_price
      out << Line.new(key: :mail, name: delivery_words(mailed), icon: "truck-fast", step: :delivery,
                      delivery: "One charge for the order", price:, document: nil)
    end

    out
  end

  def append_ticket(out)
    ticket = @presenter.ticket
    return unless ticket

    if @presenter.using_staff_credential?
      out << Line.new(key: :ticket, name: "Staff Credential", icon: "id-card", step: :ticket,
                      delivery: DELIVERY_STAFF_CREDENTIAL, price: 0, document: ticket)
    else
      out << Line.new(key: :ticket, name: "Special Price Ticket", icon: "ticket", step: :ticket,
                      delivery: delivery_words(ticket), price: @info.spt_cost, document: ticket)
    end
  end

  def append_vehicle_pass(out)
    vp = @presenter.vehicle_pass
    return unless vp

    if @presenter.using_staff_credential?
      out << Line.new(key: :pass, name: "Vehicle Pass", icon: "car-side", step: :pass,
                      delivery: DELIVERY_STAFF_CREDENTIAL, price: 0, document: vp)
    else
      out << Line.new(key: :pass, name: "Vehicle Pass", icon: "car-side", step: :pass,
                      delivery: delivery_words(@presenter.ticket || vp), price: @info.sp_vp_cost,
                      document: vp)
    end
  end

  def append_mail(out)
    return unless @presenter.using_special_priced_ticket? && @presenter.using_mail?

    ticket = @presenter.ticket
    price = ticket.delivery_postal? ? @info.mail_standard_price : @info.mail_priority_price
    out << Line.new(key: :mail, name: delivery_words(ticket), icon: "truck-fast", step: :delivery,
                    delivery: "One charge for the order", price:, document: nil)
  end

  def append_saps(out)
    if !@presenter.using_staff_credential? && @presenter.effective_sap
      out << Line.new(key: :sap, name: "Setup Access Pass (SAP)", icon: "passport", step: :early,
                      delivery: "Email", price: 0, document: @presenter.effective_sap)
    end

    @presenter.sap_so_list.each do |so|
      out << Line.new(key: :"sap_so_#{so.id}", name: "SAP for #{so.name}", icon: "passport", step: :early,
                      delivery: "Email", price: 0, document: so)
    end
  end

  def append_gifts(out)
    @package.gift_items.select(&:is_using?).each do |gift|
      out << Line.new(key: :"gift_#{gift.id}", name: "Gift Ticket", icon: "gift", step: :gift,
                      delivery: delivery_words(gift), price: 0, document: gift)
    end
  end

  def delivery_words(document)
    TicketSteps::DELIVERY_LABELS.fetch(document.delivery_method, DELIVERY_NOT_CHOSEN)
  end
end
