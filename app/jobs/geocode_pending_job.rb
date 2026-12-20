# frozen_string_literal: true

# Works through people whose mailing address is waiting to be geocoded: the
# initial backfill and anyone whose own job was lost or ran before the API key
# was set.
class GeocodePendingJob < ApplicationJob
  BATCH_SIZE = 500
  MAX_SERVICE_ERRORS = 3

  def perform(limit: BATCH_SIZE)
    return if Setting.get_value(Setting::GOOGLE_GEOCODING_API).blank?

    pending_ids = Person.where(geocoding_status: Person::GEOCODING_PENDING)
                        .order(:id)
                        .limit(limit)
                        .pluck(:id)

    service_errors = 0
    pending_ids.each do |id|
      person = Person.find_by(id:, geocoding_status: Person::GEOCODING_PENDING)
      next if person.nil?

      begin
        PersonGeocoder.call(person)
      rescue PersonGeocoder::ServiceError
        service_errors += 1
        break if service_errors >= MAX_SERVICE_ERRORS
      end
    end
  end
end
