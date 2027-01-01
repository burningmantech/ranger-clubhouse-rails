# frozen_string_literal: true

module AgreementHelper
  # Badge configuration by status
  BADGES = {
    signed: { text: "signed", variant: :success, aria_label: "Status: Agreement signed" },
    pending: { text: "available to sign", variant: :warning, aria_label: "Status: Available to sign" },
    not_available: { text: "coming soon", variant: :secondary, aria_label: "Status: Not available yet" }
  }.freeze

  # Icon configuration by status
  ICONS = {
    signed: { name: "circle-check", style: :solid },
    pending: { name: "pen-to-square", style: :solid },
    not_available: { name: "clock", style: :solid }
  }.freeze

  def agreement_status(agreement)
    if agreement.signed
      :signed
    elsif agreement.available
      :pending
    else
      :not_available
    end
  end

  def agreement_badge(agreement)
    status = agreement_status(agreement)
    config = BADGES.fetch(status)

    ui_badge(config[:text], config[:variant], size: "sm", "aria-label": config[:aria_label])
  end

  def agreement_icon(agreement)
    status = agreement_status(agreement)
    config = ICONS.fetch(status)

    icon_class = case status
                 when :signed then "icon-success"
                 when :pending then "icon-warning"
                 else "text-stone-icon"
                 end

    fa_icon(config[:name], config[:style], { class: icon_class })
  end
end
