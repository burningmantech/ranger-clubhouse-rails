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
    raw = scoped_params(:filter, :country, :region, :state, :within, :for_country, statuses: [])
    @filters = PeopleLocationMapReport.filters(
      country: raw[:country],
      region: raw[:region],
      state: raw[:state],
      statuses: raw[:statuses],
      within: raw[:within],
      for_country: raw[:for_country]
    )
    @result = PeopleLocationMapReport.execute(@filters)

    respond_to do |format|
      format.html do
        @countries = PeopleLocationMapReport.countries
        @map_key, @map_id = configured_map_settings
      end
      format.csv { send_csv(csv_rows(@result.areas), filename: "people-location-map.csv") }
    end
  end

  private

  # Coordinates stay out of the CSV so exported data cannot be plotted on a
  # non-Google map.
  def csv_rows(areas)
    [["Area", "People"]] + areas.map { |area| [area.label, area.count] }
  end

  # Returns [browser_key, map_id] when both settings are set and the browser key
  # does not duplicate the server-side geocoding credential. If an Admin pastes
  # the geocoding key into the browser setting, treat the map as unconfigured
  # rather than print that credential into the page.
  def configured_map_settings
    values = Setting.get_value([
      Setting::GOOGLE_MAPS_BROWSER_KEY,
      Setting::GOOGLE_MAPS_MAP_ID,
      Setting::GOOGLE_GEOCODING_API
    ])

    key = values[Setting::GOOGLE_MAPS_BROWSER_KEY].to_s.strip
    map_id = values[Setting::GOOGLE_MAPS_MAP_ID].to_s.strip
    geocoding_key = values[Setting::GOOGLE_GEOCODING_API].to_s.strip

    return [nil, nil] if key.blank? || map_id.blank?
    return [nil, nil] if geocoding_key.present? && key == geocoding_key

    [key, map_id]
  end
end
