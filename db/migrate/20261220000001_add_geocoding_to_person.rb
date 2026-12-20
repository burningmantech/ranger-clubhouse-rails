# frozen_string_literal: true

# Geocoded coordinates and lookup status for a person's mailing address.
# Every existing row takes the default "none" and null coordinates.
class AddGeocodingToPerson < ActiveRecord::Migration[8.1]
  def change
    add_column :person, :latitude, :decimal, precision: 10, scale: 7, if_not_exists: true
    add_column :person, :longitude, :decimal, precision: 10, scale: 7, if_not_exists: true
    add_column :person, :geocoding_status, :string, limit: 16, default: "none", null: false, if_not_exists: true
  end
end
