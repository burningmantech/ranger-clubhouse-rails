# frozen_string_literal: true

# Test-only controller providing isolated fixtures for system tests.
# Guarded by Rails.env.test? — routes are only defined in test env, and the
# controller checks again, so a route added later cannot open it elsewhere.
class TestHarnessController < ApplicationController
  skip_before_action :require_authentication
  before_action { head :not_found unless Rails.env.test? }

  def autocomplete_fixture
    render layout: false
  end

  def search_bar_fixture
    render layout: false
  end

  def location_map_fixture
    @areas = [
      PeopleLocationMapReport::Area.new(label: "Oakland, CA", person_ids: (1..142).to_a, latitude: 37.8, longitude: -122.3),
      PeopleLocationMapReport::Area.new(label: "Reno, NV", person_ids: (1..24).to_a, latitude: 39.5, longitude: -119.8),
      PeopleLocationMapReport::Area.new(label: '<b>Elko</b> & "East", NV', person_ids: [1], latitude: 40.8, longitude: -115.8)
    ]
    @area_url = people_location_map_area_path unless params[:people] == "0"
    @api_key = params[:key].presence || "test-browser-key"
    @map_id = "test-map-id"
    render layout: false
  end
end
