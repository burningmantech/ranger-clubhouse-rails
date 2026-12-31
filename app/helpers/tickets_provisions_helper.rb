# frozen_string_literal: true

# Select options and formatting for the Tickets & Provisions pages, the person
# admin ones and Me › Tickets.
module TicketsProvisionsHelper
  # Grouped like the Ember admin form. SAP labels are spelled out here (the
  # model's short labels are for tables), so only the ticket/VP labels derive.
  ACCESS_DOCUMENT_TYPE_OPTIONS = [
    ["Regular Items", [
      [AccessDocument::TYPE_LABELS.fetch(AccessDocument::SPT), AccessDocument::SPT],
      [AccessDocument::TYPE_LABELS.fetch(AccessDocument::STAFF_CREDENTIAL), AccessDocument::STAFF_CREDENTIAL],
      ["Setup Access Pass", AccessDocument::SAP],
      ["S.O. Setup Access Pass", AccessDocument::SAPSO],
      [AccessDocument::TYPE_LABELS.fetch(AccessDocument::VEHICLE_PASS_GIFT), AccessDocument::VEHICLE_PASS_GIFT],
      [AccessDocument::TYPE_LABELS.fetch(AccessDocument::VEHICLE_PASS_SP), AccessDocument::VEHICLE_PASS_SP]
    ]],
    ["Gift Items", [
      [AccessDocument::TYPE_LABELS.fetch(AccessDocument::GIFT), AccessDocument::GIFT]
    ]],
    ["Late Season Directed", [
      [AccessDocument::TYPE_LABELS.fetch(AccessDocument::LSD), AccessDocument::LSD],
      ["LSD Vehicle Pass", AccessDocument::VEHICLE_PASS_LSD]
    ]]
  ].freeze

  ACCESS_DOCUMENT_STATUS_OPTIONS =
    (AccessDocument::CURRENT_STATUSES + AccessDocument::INVALID_STATUSES)
      .sort.map { |status| [status, status] }.freeze

  # Email is excluded: the model forces it for SAP types, it is never chosen.
  DELIVERY_METHOD_OPTIONS =
    AccessDocument::DELIVERY_LABELS.except(AccessDocument::DELIVERY_EMAIL)
                                   .map { |value, label| [label, value] }.freeze

  # Meals has no single model label (it is built from the period flags).
  PROVISION_TYPE_OPTIONS = [
    ["Meals", Provision::MEALS],
    [Provision::TYPE_LABELS.fetch(Provision::WET_SPOT), Provision::WET_SPOT],
    [Provision::TYPE_LABELS.fetch(Provision::EVENT_RADIO), Provision::EVENT_RADIO],
    [Provision::TYPE_LABELS.fetch(Provision::RADIO_SHIFT), Provision::RADIO_SHIFT],
    [Provision::TYPE_LABELS.fetch(Provision::RADIO_GROUP), Provision::RADIO_GROUP]
  ].freeze

  PROVISION_STATUS_OPTIONS =
    (Provision::CURRENT_STATUSES + Provision::INVALID_STATUSES)
      .map { |status| [status, status] }.freeze

  # Allocation is a boolean column, so the filter that reads it needs its own
  # vocabulary. One source for the select, the chip label, and the values the
  # controller will accept.
  PROVISION_ALLOCATED_OPTIONS = [["Allocated", "1"], ["Not allocated", "0"]].freeze

  def access_document_year_options
    year_span(9)
  end

  def provision_year_options
    year_span(4)
  end

  # The radio asset groups a radio group provision can grant from, for
  # grouped_options_for_select: "Active" before "Inactive", an empty half left out.
  def provision_radio_group_options
    AssetGroup.grouped_options(AssetGroup.where(type: Asset::TYPE_RADIO).by_title)
  end

  # Access date choices for SC / SAP / S.O. SAP documents: unspecified, any
  # time, or one of the setting-defined selectable dates. A current
  # out-of-range date is kept so editing doesn't silently drop it.
  def admission_date_options(document, ticketing_info)
    options = [["Unspecified", ""], ["Any time", AccessDocument::ADMISSION_ANY]]

    ticketing_info.sap_selectable_dates.each do |date|
      options << [wday_month_day_format(date, year: true), date.iso8601]
    end

    current = document.access_date&.to_date
    if current && options.none? { |_label, value| value == current.iso8601 }
      options << ["#{wday_month_day_format(current, year: true)} (current)", current.iso8601]
    end

    options
  end

  # Access-date table cell: "Any", the date, or an em dash.
  def access_date_label(document)
    if document.access_any_time
      "Any"
    elsif document.access_date
      # The person page lists documents from several years, so the date keeps its year.
      wday_month_day_format(document.access_date, year: true)
    else
      "—"
    end
  end

  # Entry date and time for a Staff Credential, SAP, or SO SAP. Access dates
  # are stored at midnight; entry opens one minute later.
  def entry_time(document)
    return nil unless document
    return "any time" if document.access_any_time
    return nil if document.access_date.blank?

    "#{wday_month_day_format(document.access_date)} @ 00:01"
  end

  # Entry phrase for running prose: "any time", "on or after Thu Aug 20 @ 00:01", or nil.
  def entry_rule(document)
    time = entry_time(document)
    return nil unless time
    return "any time" if document.access_any_time

    "on or after #{time}"
  end

  def ticket_step_question(text)
    tag.h3(text, id: "ticket-question", tabindex: -1, class: "heading-title text-heading scroll-mt-24 mb-3")
  end

  def ticket_step_help(&block)
    tag.div(tag.dl(capture(&block), class: "instruction-list"), class: "mt-4 pt-3 border-t border-base-300")
  end

  def ticket_step_box(icon: "lock", &block)
    tag.div(class: "p-3 bg-base-200 rounded-lg flex items-start gap-2") do
      safe_join([
        fa_icon(icon, :solid, class: "text-stone-icon mt-0.5 shrink-0"),
        tag.div(capture(&block))
      ])
    end
  end

  def ticket_so_removal_confirm(action_question, sap_so_list)
    return nil if sap_so_list.empty?

    names = sap_so_list.map(&:name).to_sentence
    noun = sap_so_list.one? ? "the SAP" : "the SAPs"
    "#{action_question} This also removes #{noun} for #{names}."
  end

  def provision_expiry_label(item, bankable:)
    return "This event only" unless bankable
    return if item.expires_on.blank?

    "Expires September #{item.expires_on.year}"
  end

  def unclaimed_ticket_note(presenter)
    return nil if presenter.ticket && presenter.using_vehicle_pass?

    missing = []
    unless presenter.ticket
      if presenter.using_gift_ticket?
        missing.push("Staff Credential", "Special Price Ticket")
      else
        missing << "ticket"
      end
    end
    missing << "Vehicle Pass" unless presenter.using_vehicle_pass?

    "No #{missing.to_sentence(two_words_connector: " or ", last_word_connector: " or ")} claimed."
  end

  def banked_summary_items(presenter)
    presenter.package.access_documents.select { |ad| ad.regular_ticket? && ad.is_banked? }.map do |doc|
      detail = doc.expiry_date ? "Use it by September #{doc.expiry_date.year}" : nil
      { name: doc.type_label, detail:, url: me_tickets_path(step: :ticket) }
    end
  end

  def unclaimed_summary_items(presenter)
    package = presenter.package
    items = []

    has_any_vp = presenter.vehicle_pass_doc.present? || package.access_documents.any? do |ad|
      [AccessDocument::VEHICLE_PASS_SP, AccessDocument::VEHICLE_PASS_GIFT].include?(ad.type) && ad.available?
    end
    if !presenter.using_vehicle_pass? && has_any_vp
      detail = presenter.ticket ? "A vehicle can't enter without one" : "Needs a claimed ticket"
      items << { name: "Vehicle Pass", detail:, url: me_tickets_path(step: :pass) }
    end

    if presenter.using_sap?
      presenter.sap_so_records.select(&:is_qualified?).each do |doc|
        name = doc.name.present? ? "SAP for #{doc.name}" : "SAP for a significant other"
        items << { name:, detail: "They can't enter early", url: me_tickets_path(step: :early) }
      end
    else
      items << { name: "Setup Access Pass", detail: "You can't enter early", url: me_tickets_path(step: :early) }
    end

    package.gift_items.select(&:is_qualified?).each do
      items << { name: "Gift Ticket", detail: "Ends after this event", url: me_tickets_path(step: :gift) }
    end

    package.lsd_items.select(&:is_qualified?).each do |doc|
      name = (doc.type == AccessDocument::LSD) ? "LSD Ticket" : "LSD Vehicle Pass"
      items << { name:, detail: "Ends after this event", url: me_tickets_lsd_path(step: :items) }
    end

    items
  end

  # Display-formatted column diffs for one change-log row.
  def access_document_change_rows(change)
    change.diffs.map do |column, old_value, new_value|
      {
        column: column.to_s.titleize,
        old_value: change_value_label(old_value),
        new_value: change_value_label(new_value)
      }
    end
  end

  def change_value_label(value)
    value.to_s.presence || "blank"
  end

  # A price: "$40" for whole dollars, "$12.50" otherwise. The mail prices are
  # float settings, which "%g" printed as "$12.5". An unset setting is nil.
  def dollars(amount)
    return if amount.nil?

    number_to_currency(amount, precision: (amount % 1).zero? ? 0 : 2)
  end

  private

  def year_span(years_ahead)
    ((Current.year - 5)..(Current.year + years_ahead)).to_a
  end
end
