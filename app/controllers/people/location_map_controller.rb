# frozen_string_literal: true

# Geographic clustering of people by area, built from geocoded coordinates.
# Not year-scoped: addresses are today's.
class People::LocationMapController < ApplicationController
  include CsvExportConcern

  layout "people"

  # The four roles that plan, train, and recruit — the same audience as People
  # by Location.
  authorize_role [Role::ADMIN, Role::MENTOR_INTERFACE, Role::TRAINING_INTERFACE, Role::VC_INTERFACE],
                 message: "Admin, Mentor, Trainer, or VC role required to view the people location map."

  def index
    raw = scoped_params(:filter, :country, :region, :state, :within, statuses: [])
    @filters = PeopleLocationMapReport.filters(
      country: raw[:country],
      region: raw[:region],
      state: raw[:state],
      statuses: raw[:statuses],
      within: raw[:within]
    )
    @result = PeopleLocationMapReport.execute(@filters)

    respond_to do |format|
      format.html { @countries = PeopleLocationMapReport.countries }
      format.csv { send_csv(csv_rows(@result.areas), filename: "people-location-map.csv") }
    end
  end

  private

  # Coordinates stay out of the CSV so exported data cannot be plotted on a
  # non-Google map.
  def csv_rows(areas)
    [["Area", "People"]] + areas.map { |area| [area.label, area.count] }
  end
end
