# frozen_string_literal: true

module TimesheetDashboardConcern
  extend ActiveSupport::Concern

  included do
    helper_method :back_to_timesheet_dashboard

    authorize_status [*Person::ACTIVE_STATUSES, Person::ECHELON]
  end

  private

  def back_to_timesheet_dashboard(year = nil)
    # Built by the view context: the helpers it calls are private on a controller.
    helpers.back_to "Timesheet", (year ? me_timesheet_dashboard_path(year:) : me_timesheet_dashboard_path)
  end
end
