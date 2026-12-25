# frozen_string_literal: true

module Person::VehiclesHelper
  def authorization_badge_label(card)
    card.authorized? ? "Authorized" : "Not authorized"
  end

  def authorization_badge_color(card)
    card.authorized? ? :success : :secondary
  end

  def authorization_authorized_by(record, person)
    return value_or_dash(nil) if record.authorized_by_id.blank?
    return "Self" if record.authorized_by_id == person.id

    person_display_link(record.authorized_by, record.authorized_by_id)
  end

  def authorization_signup_empty_message(card, is_current_year:)
    return "No position grants this through a sign-up." unless card.supports_signups

    is_current_year ? "Holds no position that needs a sign-up." : "No sign-up granted this."
  end

  def authorization_signup_shift_line(shift, person)
    record = shift.record
    date = datetime_format(record.authorized_at, year: true)

    detail =
      if record.authorized_by_id.present?
        by = authorization_authorized_by(record, person)
        date.present? ? safe_join([date, " by ", by]) : safe_join(["by ", by])
      elsif date.present?
        safe_join(["automatically ", date])
      else
        "automatically"
      end

    start = shift.slot ? datetime_format(shift.slot.begins, tz: shift.slot.timezone) : ""
    if start.present?
      safe_join([start, " shift, authorized ", detail])
    else
      safe_join(["Authorized ", detail])
    end
  end

  def authorization_action_button(card, person, year:)
    if card.manual
      message = "Delete #{person.callsign}'s #{card.label} authorization? This cannot be undone."
      others = card.other_authorization_names
      if others.any?
        message = "#{message} It stays authorized through #{others.to_sentence}."
      end

      button_link(
        "Delete Authorization", :secondary,
        update_authorization_person_vehicles_path(person, year:, authorizations: { card.type => "0" }),
        method: :patch,
        data: {
          turbo_confirm: confirm_modal_dialog(
            title: "Delete Authorization",
            message:,
            confirm_label: "Delete Authorization",
            variant: :error
          )
        }
      )
    elsif !card.authorized? || card.type == PersonAuthorization::PERSONAL_VEHICLE
      button_link(
        "Authorize", :secondary,
        update_authorization_person_vehicles_path(person, year:, authorizations: { card.type => "1" }),
        method: :patch,
        data: {
          turbo_confirm: confirm_modal_dialog(
            title: "Authorize",
            message: "Authorize #{person.callsign} for #{card.label}? " \
                     "You will be shown as the person who authorized it.",
            confirm_label: "Authorize"
          )
        }
      )
    end
  end
end
