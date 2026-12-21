# frozen_string_literal: true

require "json"
require "net/http"
require "openssl"

# Resolves a Person's mailing address to coordinates via Google's Geocoding API
# and records the outcome directly on the person row.
class PersonGeocoder
  URL = "https://maps.googleapis.com/maps/api/geocode/json"

  class ServiceError < StandardError; end      # nothing wrong with this address: key, quota, network
  class NotConfigured < ServiceError; end      # the setting is blank

  # Result types too broad to place a person: Google answers with the centre of
  # the state or country when it cannot resolve the street or city.
  COARSE_RESULT_TYPES = {
    "country" => "country",
    "administrative_area_level_1" => "state"
  }.freeze

  NETWORK_ERRORS = [
    Timeout::Error,
    SocketError,
    SystemCallError,
    OpenSSL::SSL::SSLError,
    IOError,
    Net::HTTPBadResponse,
    Net::ProtocolError
  ].freeze

  DEFAULT_FETCHER = lambda do |uri|
    response = Net::HTTP.start(uri.hostname, uri.port, use_ssl: uri.scheme == "https",
                                                       open_timeout: 5, read_timeout: 5) do |http|
      http.get(uri.request_uri)
    end
    body = response.body.to_s
    return body if response.is_a?(Net::HTTPSuccess)
    # Google answers refused requests (e.g. INVALID_REQUEST) with HTTP 400 and a JSON body;
    # let handle_payload read the status so the person is marked failed instead of stuck pending.
    return body if response.is_a?(Net::HTTPClientError) && body.lstrip.start_with?("{")

    raise ServiceError, "Geocoding request failed (HTTP #{response.code})"
  rescue *NETWORK_ERRORS => e
    raise ServiceError, "Geocoding request failed (#{e.class}): #{e.message}"
  end

  # Callable taking a URI and answering the response body String; returns the body for 2xx
  # answers and 4xx answers with a JSON object body, and raises ServiceError for anything else
  # or a network failure. Tests replace it; nothing else does.
  class_attribute :fetcher, instance_accessor: false, default: DEFAULT_FETCHER

  class << self
    # @return [Symbol] :success, :failed, :none or :stale
    def call(person)
      address_snapshot = person.slice(*Person::GEOCODING_ADDRESS_FIELDS)
      address = person.geocoding_address
      if address.blank?
        person.update_columns(latitude: nil, longitude: nil, geocoding_status: Person::GEOCODING_NONE)
        return :none
      end

      api_key = Setting.get_value(Setting::GOOGLE_GEOCODING_API)
      raise NotConfigured, "The GoogleGeocodingAPI setting is not set." if api_key.blank?

      body = fetch_body(person, address, api_key)
      payload = parse_payload(person, body)
      handle_payload(person, address_snapshot, payload)
    end

    private

    def fetch_body(person, address, api_key)
      uri = URI(URL)
      uri.query = URI.encode_www_form(address:, key: api_key)
      fetcher.call(uri)
    rescue ServiceError => e
      record_error(person, status: nil, error_message: e.message)
      raise
    rescue *NETWORK_ERRORS => e
      record_error(person, status: nil, error_message: e.message)
      raise ServiceError, "Geocoding request failed (#{e.class}): #{e.message}"
    end

    def parse_payload(person, body)
      payload = JSON.parse(body.to_s)
      unless payload.is_a?(Hash)
        record_error(person, status: nil, error_message: "Unexpected JSON response")
        raise ServiceError, "Geocoding returned unexpected JSON"
      end

      payload
    rescue JSON::ParserError => e
      record_error(person, status: nil, error_message: e.message)
      raise ServiceError, "Geocoding returned invalid JSON"
    end

    def handle_payload(person, address_snapshot, payload)
      status = payload["status"]
      error_message = payload["error_message"]

      case status
      when "OK"
        handle_ok(person, address_snapshot, payload, status:, error_message:)
      when "ZERO_RESULTS", "INVALID_REQUEST"
        handle_address_failure(person, address_snapshot, status:, error_message:)
      else
        record_error(person, status:, error_message:)
        detail = status.present? ? status : "missing status"
        raise ServiceError, "Geocoding failed (#{detail})"
      end
    end

    def handle_ok(person, address_snapshot, payload, status:, error_message:)
      result = payload["results"].is_a?(Array) ? payload["results"].first : nil
      geometry = result.is_a?(Hash) ? result["geometry"] : nil
      location = geometry.is_a?(Hash) ? geometry["location"] : nil
      lat = location.is_a?(Hash) ? location["lat"] : nil
      lng = location.is_a?(Hash) ? location["lng"] : nil

      unless valid_coordinate?(lat, -90..90) && valid_coordinate?(lng, -180..180)
        message = error_message.presence || "OK response missing usable coordinates"
        record_error(person, status:, error_message: message)
        raise ServiceError, "Geocoding returned OK without usable coordinates"
      end

      if (coarse_label = coarse_result_label(result))
        return handle_address_failure(
          person,
          address_snapshot,
          status:,
          error_message: "OK response matched only a #{coarse_label}"
        )
      end

      updated = guarded_update(
        person,
        address_snapshot,
        latitude: lat,
        longitude: lng,
        geocoding_status: Person::GEOCODING_SUCCESS
      )
      return :stale if updated.zero?

      data = {
        latitude: lat,
        longitude: lng,
        location_type: geometry["location_type"],
        partial_match: result["partial_match"] == true
      }
      ActionLog.record(Current.person, "geocoding-success", "", data, person.id)
      :success
    end

    def handle_address_failure(person, address_snapshot, status:, error_message:)
      updated = guarded_update(
        person,
        address_snapshot,
        latitude: nil,
        longitude: nil,
        geocoding_status: Person::GEOCODING_FAILED
      )
      return :stale if updated.zero?

      record_error(person, status:, error_message:)
      :failed
    end

    def guarded_update(person, address_snapshot, attributes)
      updated = Person.where(id: person.id).where(address_snapshot).update_all(attributes)
      person.reload if updated.positive?
      updated
    end

    def record_error(person, status:, error_message:)
      ErrorLog.record(
        "geocoding-failed",
        data: { person_id: person.id, status:, error_message: }
      )
    end

    def coarse_result_label(result)
      types = result["types"]
      return nil unless types.is_a?(Array)

      matched = types.find { |type| COARSE_RESULT_TYPES.key?(type) }
      COARSE_RESULT_TYPES[matched]
    end

    def valid_coordinate?(value, range)
      (value.is_a?(Integer) || value.is_a?(Float)) && range.cover?(value)
    end
  end
end
