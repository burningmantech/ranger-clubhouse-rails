# frozen_string_literal: true

# Marks every existing person who has a mailing address (street1, city, or zip)
# as pending geocoding so GeocodePendingJob fills in their coordinates in the
# background. The recurring job, not this migration, asks Google.
class MarkPersonAddressesForGeocoding < ActiveRecord::Migration[8.1]
  class MigrationPerson < ActiveRecord::Base
    self.table_name = "person"
  end

  def up
    has_address = MigrationPerson.where.not(street1: "")
                                 .or(MigrationPerson.where.not(city: ""))
                                 .or(MigrationPerson.where.not(zip: ""))

    MigrationPerson.where(geocoding_status: "none")
                   .merge(has_address)
                   .update_all(geocoding_status: "pending")
  end

  def down
    MigrationPerson.where(geocoding_status: "pending").update_all(geocoding_status: "none")
  end
end
