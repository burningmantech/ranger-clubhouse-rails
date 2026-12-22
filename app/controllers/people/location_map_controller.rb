# frozen_string_literal: true

# Geographic clustering of people by area, built from geocoded coordinates.
# Not year-scoped: addresses are today's. The one year on the page belongs to
# the training filter.
class People::LocationMapController < ApplicationController
  include CsvExportConcern

  layout "people"

  # The four roles that plan, train, and recruit — the same audience as People
  # by Location.
  authorize_role [Role::ADMIN, Role::MENTOR_INTERFACE, Role::TRAINING_INTERFACE, Role::VC_INTERFACE],
                 message: "Admin, Mentor, Trainer, or VC role required to view the people location map."

  def index
    raw = scoped_params(:filter, :country, :region, :state, :within, :for_country,
                        :years, :training, :training_year, :training_result, statuses: [])
    @filters = PeopleLocationMapReport.filters(
      country: raw[:country],
      region: raw[:region],
      state: raw[:state],
      statuses: raw[:statuses],
      within: raw[:within],
      for_country: raw[:for_country],
      years: raw[:years],
      training: raw[:training],
      training_year: raw[:training_year],
      training_result: raw[:training_result]
    )
    @result = PeopleLocationMapReport.execute(@filters)

    respond_to do |format|
      format.html do
        @countries = PeopleLocationMapReport.countries
        @trainings = PeopleLocationMapReport.trainings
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

  # Returns [browser_key, map_id] when the browser key, the Map ID and the
  # geocoding key are all set. The browser key may be the same key as the
  # geocoding key (owner's ruling 2026-12-21); the page then prints that key.
  def configured_map_settings
    values = Setting.get_value([
      Setting::GOOGLE_MAPS_BROWSER_KEY,
      Setting::GOOGLE_MAPS_MAP_ID,
      Setting::GOOGLE_GEOCODING_API
    ])

    key = values[Setting::GOOGLE_MAPS_BROWSER_KEY].to_s.strip
    map_id = values[Setting::GOOGLE_MAPS_MAP_ID].to_s.strip
    geocoding_key = values[Setting::GOOGLE_GEOCODING_API].to_s.strip

    return [nil, nil] if key.blank? || map_id.blank? || geocoding_key.blank?

    [key, map_id]
  end
end
