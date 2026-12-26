# frozen_string_literal: true

# Shared setup for the person timesheet admin controller tests.
module TimesheetAdminTestHelper
  def ensure_role(id, title)
    role = Role.find_or_initialize_by(id:)
    role.title = title
    role.save!
  end

  def grant_role(person, role_id)
    PersonRole.find_or_create_by!(person_id: person.id, role_id:)
    RoleManager.purge_person(person.id.to_s)
  end

  # Holds Training Interface only through the seasonal permission, whose setting is on.
  def grant_seasonal_trainer(person)
    ensure_role(Role::TRAINING_INTERFACE, "Trainer")
    ensure_role(Role::TRAINING_INTERFACE_SEASONAL, "Trainer Seasonal")
    Setting.find_or_initialize_by(name: Setting::TRAINING_SEASONAL_ROLE_ENABLED).update!(value: "true")
    grant_role(person, Role::TRAINING_INTERFACE_SEASONAL)
  end

  def confirm_timesheet_for(person, year)
    event = PersonEvent.first_or_new_for_person_year(person.id, year)
    event.timesheet_confirmed = true
    event.timesheet_confirmed_at = Current.time
    event.save!(validate: false)
  end
end
