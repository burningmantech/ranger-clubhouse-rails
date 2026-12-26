# frozen_string_literal: true

# Geographic clustering of people by area, built from geocoded coordinates.
# Not year-scoped: addresses are today's. The one year on the page belongs to
# the training filter.
class People::LocationMapController < ApplicationController
  include CsvExportConcern

  layout "people"

  before_action :authorize_location_map
  # Names beside a place are People by Location's to show, so its roles see them
  # and an ART trainer, who reaches this page for its counts, does not.
  authorize_ability :see_area_people, only: :area,
                    roles: People::PeopleByLocationController.authorized_roles, granted_only: true,
                    deny_to: :me_root_path,
                    message: "Admin, Mentor, Trainer, or VC role required to see who is in an area."
  before_action :load_result

  def index
    respond_to do |format|
      format.html do
        @countries = PeopleLocationMapReport.countries
        @trainings = PeopleLocationMapReport.trainings
        @map_key, @map_id = configured_map_settings
      end
      format.csv { send_csv(csv_rows(@result.areas), filename: "people-location-map.csv") }
    end
  end

  # The people behind one bubble, for the slide-out. An area has no id: it is
  # found by the position its bubble was drawn at, which moves when the people
  # in it change.
  def area
    latitude, longitude = params.values_at(:lat, :lng).map { |value| value.to_s.to_f }
    @area = @result.areas.find { |area| area.latitude == latitude && area.longitude == longitude }

    unless @area
      return render turbo_stream: ui_toast_stream("That area has changed. Reload the page to redraw the map.", :warning)
    end

    @people = Person.where(id: @area.person_ids).select(:id, :callsign, :status).order(:callsign)
  end

  private

  def load_result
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
  end

  def authorize_location_map
    return if PeopleLocationMapReport.viewable_by?(Current.person)

    not_authorized_redirect("Admin, Mentor, Trainer, ART Trainer, or VC role required to view the people location map.")
  end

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
