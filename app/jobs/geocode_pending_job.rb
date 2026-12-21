# frozen_string_literal: true

# Works through people whose mailing address is waiting to be geocoded: the
# initial backfill and anyone whose own job was lost or ran before the API key
# was set.
#
# Pending ids are sampled in random order so a few stuck people whose lookups
# keep raising cannot sit at the head of every run and starve everyone behind
# them. Only consecutive service errors stop a run: a bad key, spent quota, or
# dead network fails every lookup in a row, while scattered failures should not
# abort the rest of the batch.
class GeocodePendingJob < ApplicationJob
  BATCH_SIZE = 500
  MAX_SERVICE_ERRORS = 3

  def perform(limit: BATCH_SIZE, random: Random.new)
    return if Setting.get_value(Setting::GOOGLE_GEOCODING_API).blank?

    pending_ids = Person.where(geocoding_status: Person::GEOCODING_PENDING)
                        .order(:id)
                        .pluck(:id)
                        .sample(limit, random:)

    consecutive_errors = 0
    pending_ids.each do |id|
      person = Person.find_by(id:, geocoding_status: Person::GEOCODING_PENDING)
      next if person.nil?

      begin
        PersonGeocoder.call(person)
        consecutive_errors = 0
      rescue PersonGeocoder::ServiceError
        consecutive_errors += 1
        break if consecutive_errors >= MAX_SERVICE_ERRORS
      end
    end
  end
end
