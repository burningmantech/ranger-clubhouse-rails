# frozen_string_literal: true

module Person::AgreementsHelper
  def agreement_status_badge(agreement, current:)
    if agreement.signed
      ui_badge("Signed", :success, icon: "circle-check", icon_type: :solid, class: "whitespace-nowrap")
    elsif !current
      ui_badge("Not signed", :secondary, icon: "circle-minus", icon_type: :solid, class: "whitespace-nowrap")
    elsif agreement.available
      ui_badge("Available to sign", :warning, icon: "pen-to-square", icon_type: :solid, class: "whitespace-nowrap")
    else
      ui_badge("Not available to sign", :secondary, icon: "circle-minus", icon_type: :solid, class: "whitespace-nowrap")
    end
  end

  def agreement_signed_by(agreement, person)
    signature = agreement.signature
    return value_or_dash(nil) unless signature
    return "Self" if signature.signed_by_id == person.id

    person_display_link(signature.signed_by, signature.signed_by_id)
  end

  def agreement_action_button(agreement, person, year:)
    title = agreement.title.delete_prefix("The ")

    if agreement.signed
      button_link(
        "Delete Signature", :secondary,
        person_agreements_path(person, year:, agreements: { agreement.tag => "0" }),
        method: :patch,
        data: {
          turbo_confirm: confirm_modal_dialog(
            title: "Delete Signature",
            message: "Delete #{person.callsign}'s signature on the #{title}? This cannot be undone.",
            confirm_label: "Delete Signature",
            variant: :error
          )
        }
      )
    else
      button_link(
        "Record Signature", :secondary,
        person_agreements_path(person, year:, agreements: { agreement.tag => "1" }),
        method: :patch,
        data: {
          turbo_confirm: confirm_modal_dialog(
            title: "Record Signature",
            message: "Record #{person.callsign}'s signature on the #{title}? " \
                     "You will be shown as the person who signed it.",
            confirm_label: "Record Signature"
          )
        }
      )
    end
  end
end
