# frozen_string_literal: true

# Test-only controller providing isolated fixtures for system tests.
# Guarded by Rails.env.test? — routes are only defined in test env.
class TestHarnessController < ApplicationController
  skip_before_action :require_authentication

  def autocomplete_fixture
    render layout: false
  end

  def search_bar_fixture
    render layout: false
  end

  def location_map_fixture
    @areas = [
      PeopleLocationMapReport::Area.new(label: "Oakland, CA", count: 142, latitude: 37.8, longitude: -122.3),
      PeopleLocationMapReport::Area.new(label: "Reno, NV", count: 24, latitude: 39.5, longitude: -119.8),
      PeopleLocationMapReport::Area.new(label: '<b>Elko</b> & "East", NV', count: 1, latitude: 40.8, longitude: -115.8)
    ]
    @api_key = params[:key].presence || "test-browser-key"
    @map_id = "test-map-id"
    render layout: false
  end
end
