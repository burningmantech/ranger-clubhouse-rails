# frozen_string_literal: true

module Person::VehiclesHelper
  def authorization_granted_through(row)
    unless row.authorized?
      return ui_badge("Not authorized", :secondary, icon: "circle-minus", icon_type: :solid, class: "whitespace-nowrap")
    end

    authorization_source_label(row)
  end

  def authorization_authorized_by(row, person)
    return value_or_dash(nil) unless row.authorized?

    record = row.record
    if record.authorized_by_id.present?
      return "Self" if record.authorized_by_id == person.id

      person_display_link(record.authorized_by, record.authorized_by_id)
    elsif row.manual?
      value_or_dash(nil)
    else
      "Automatic"
    end
  end

  def authorization_action_button(row, person, year:)
    if !row.authorized?
      button_link(
        "Authorize", :secondary,
        update_authorization_person_vehicles_path(person, year:, authorizations: { row.authorization_type => "1" }),
        method: :patch,
        data: {
          turbo_confirm: confirm_modal_dialog(
            title: "Authorize",
            message: "Authorize #{person.callsign} for #{row.label}? " \
                     "You will be shown as the person who authorized it.",
            confirm_label: "Authorize"
          )
        }
      )
    elsif row.manual?
      message = "Delete #{person.callsign}'s #{row.label} authorization? This cannot be undone."
      if row.other_rows.any?
        others = row.other_rows.map { |other| authorization_source_text(other) }.to_sentence
        message = "#{message} It stays authorized through #{others}."
      end

      button_link(
        "Delete Authorization", :secondary,
        update_authorization_person_vehicles_path(person, year:, authorizations: { row.authorization_type => "0" }),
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
    end
  end

  private

  def authorization_source_label(row)
    record = row.record
    return authorization_source_text(row) unless record.authorized_thru == PersonAuthorization::THRU_SIGNUP && row.slot

    title = row.source_title || "Position ##{row.slot.position_id}"
    start = datetime_format(row.slot.begins, tz: row.slot.timezone)
    start.present? ? safe_join(["Sign-up: #{title}, ", start]) : "Sign-up: #{title}"
  end

  def authorization_source_text(row)
    record = row.record
    case record.authorized_thru
    when PersonAuthorization::MANUAL
      "Manual"
    when PersonAuthorization::AUTOMATIC
      "Automatic import"
    when PersonAuthorization::THRU_TEAM
      row.source_title ? "Team: #{row.source_title}" : "Team ##{record.entity_id}"
    when PersonAuthorization::THRU_POSITION
      row.source_title ? "Position: #{row.source_title}" : "Position ##{record.entity_id}"
    when PersonAuthorization::THRU_SIGNUP
      return "Sign-up ##{record.entity_id}" unless row.slot

      title = row.source_title || "Position ##{row.slot.position_id}"
      start = row.slot.begins&.strftime(DateTimeHelper::MONTH_DAY_TIME)
      start.present? ? "Sign-up: #{title}, #{start}" : "Sign-up: #{title}"
    end
  end
end
