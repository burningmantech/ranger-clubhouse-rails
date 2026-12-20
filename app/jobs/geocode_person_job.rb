# frozen_string_literal: true

# Geocodes a single person's mailing address after it changes. Leaves the
# person pending when Google cannot be reached or the API key is not configured
# yet, so the recurring GeocodePendingJob picks them up later.
class GeocodePersonJob < ApplicationJob
  def perform(person_id)
    person = Person.find_by(id: person_id)
    return if person.nil? || person.geocoding_status != Person::GEOCODING_PENDING

    PersonGeocoder.call(person)
  rescue PersonGeocoder::ServiceError
    nil
  end
end
