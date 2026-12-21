# frozen_string_literal: true

require "socket"
require "test_helper"

class PersonGeocoderTest < ActiveSupport::TestCase
  include GeocoderTestHelper

  API_KEY = "test-key"

  setup do
    @person = person(:active_ranger)
    @person.update_columns(
      street1: "123 Main St",
      apt: "",
      street2: "",
      city: "San Francisco",
      state: "California",
      zip: "94102",
      country: "United States",
      latitude: nil,
      longitude: nil,
      geocoding_status: Person::GEOCODING_PENDING
    )
    Setting.find!(Setting::GOOGLE_GEOCODING_API).update!(value: API_KEY)
    Current.reset
  end

  teardown do
    Current.reset
  end

  test "OK stores coordinates, marks success, logs geocoding-success, and skips person-update" do
    answer = ok_answer(lat: 37.7749295, lng: -122.4194155, location_type: "ROOFTOP", partial_match: true)

    result = nil
    requests = nil
    assert_difference -> { ActionLog.where(event: "geocoding-success").count }, 1 do
      assert_no_difference -> { ActionLog.where(event: "person-update").count } do
        assert_no_difference -> { ErrorLog.count } do
          with_fake_geocoder(answer) do |captured|
            result = PersonGeocoder.call(@person)
            requests = captured
          end
        end
      end
    end

    assert_equal :success, result
    assert_equal Person::GEOCODING_SUCCESS, @person.geocoding_status
    assert_in_delta 37.7749295, @person.latitude.to_f, 1e-7
    assert_in_delta(-122.4194155, @person.longitude.to_f, 1e-7)

    reloaded = Person.find(@person.id)
    assert_equal Person::GEOCODING_SUCCESS, reloaded.geocoding_status
    assert_in_delta 37.7749295, reloaded.latitude.to_f, 1e-7
    assert_in_delta(-122.4194155, reloaded.longitude.to_f, 1e-7)

    assert_equal 1, requests.size
    uri = requests.first
    assert_equal URI(PersonGeocoder::URL).host, uri.host
    assert_equal URI(PersonGeocoder::URL).path, uri.path
    query = URI.decode_www_form(uri.query).to_h
    assert_equal @person.geocoding_address, query["address"]
    assert_equal API_KEY, query["key"]

    log = ActionLog.where(event: "geocoding-success").order(:id).last
    assert_nil log.person_id
    assert_equal @person.id, log.target_person_id
    assert_equal "", log.message
    assert_equal(
      {
        "latitude" => 37.7749295,
        "longitude" => -122.4194155,
        "location_type" => "ROOFTOP",
        "partial_match" => true
      },
      log.data
    )
    assert_not_includes log.data.to_json, API_KEY
    assert_not_includes log.data.to_json, @person.street1
  end

  test "OK defaults partial_match to false when omitted" do
    answer = ok_answer(lat: 37.7749, lng: -122.4194, location_type: "APPROXIMATE")

    with_fake_geocoder(answer) do
      assert_equal :success, PersonGeocoder.call(@person)
    end

    log = ActionLog.where(event: "geocoding-success").order(:id).last
    assert_equal false, log.data["partial_match"]
    assert_equal "APPROXIMATE", log.data["location_type"]
  end

  test "OK with state-level or country-level types fails, clears coordinates, and logs ErrorLog" do
    [
      [["administrative_area_level_1", "political"], "state"],
      [["country", "political"], "country"],
      [["political", "country"], "country"]
    ].each do |types, expected_word|
      @person.update_columns(latitude: 37.7749, longitude: -122.4194, geocoding_status: Person::GEOCODING_SUCCESS)
      answer = ok_answer(lat: 39.8283, lng: -98.5795, location_type: "APPROXIMATE", partial_match: true, types:)

      result = nil
      assert_difference -> { ErrorLog.where(error_type: "geocoding-failed").count }, 1 do
        assert_no_difference -> { ActionLog.count } do
          with_fake_geocoder(answer) do
            result = PersonGeocoder.call(@person)
          end
        end
      end

      assert_equal :failed, result
      assert_equal Person::GEOCODING_FAILED, @person.geocoding_status
      assert_nil @person.latitude
      assert_nil @person.longitude

      reloaded = Person.find(@person.id)
      assert_equal Person::GEOCODING_FAILED, reloaded.geocoding_status
      assert_nil reloaded.latitude
      assert_nil reloaded.longitude

      error_log = ErrorLog.where(error_type: "geocoding-failed").order(:id).last
      assert_equal @person.id, error_log.data["person_id"]
      assert_equal "OK", error_log.data["status"]
      assert_includes error_log.data["error_message"].downcase, expected_word
      assert_not_includes error_log.data.to_json, API_KEY
    end
  end

  test "stale address during coarse-type OK skips write, skips logs, and returns :stale" do
    @person.update_columns(latitude: 37.7749, longitude: -122.4194, geocoding_status: Person::GEOCODING_SUCCESS)

    fake = lambda do |_uri|
      Person.where(id: @person.id).update_all(city: "Oakland")
      ok_answer(lat: 39.8283, lng: -98.5795, types: ["administrative_area_level_1", "political"])
    end

    result = nil
    assert_no_difference -> { ErrorLog.count } do
      assert_no_difference -> { ActionLog.count } do
        with_fake_geocoder(fake) do
          result = PersonGeocoder.call(@person)
        end
      end
    end

    assert_equal :stale, result
    reloaded = Person.find(@person.id)
    assert_equal "Oakland", reloaded.city
    assert_equal Person::GEOCODING_SUCCESS, reloaded.geocoding_status
    assert_in_delta 37.7749, reloaded.latitude.to_f, 1e-4
    assert_in_delta(-122.4194, reloaded.longitude.to_f, 1e-4)
  end

  test "OK with locality, postal, county, street, missing, empty, or non-Array types succeeds" do
    [
      { types: ["locality", "political"], partial_match: true },
      { types: ["postal_code"], partial_match: false },
      { types: ["administrative_area_level_2", "political"], partial_match: nil },
      { types: ["street_address"], partial_match: nil },
      { types: :omit, partial_match: nil },
      { types: nil, partial_match: nil },
      { types: [], partial_match: nil },
      { types: "country", partial_match: nil },
      { types: { "country" => true }, partial_match: nil }
    ].each do |case_opts|
      @person.update_columns(latitude: nil, longitude: nil, geocoding_status: Person::GEOCODING_PENDING)
      answer = ok_answer(lat: 37.7749, lng: -122.4194, location_type: "APPROXIMATE", **case_opts)

      result = nil
      assert_difference -> { ActionLog.where(event: "geocoding-success").count }, 1 do
        assert_no_difference -> { ErrorLog.count } do
          with_fake_geocoder(answer) do
            result = PersonGeocoder.call(@person)
          end
        end
      end

      assert_equal :success, result
      reloaded = Person.find(@person.id)
      assert_equal Person::GEOCODING_SUCCESS, reloaded.geocoding_status
      assert_in_delta 37.7749, reloaded.latitude.to_f, 1e-4
      assert_in_delta(-122.4194, reloaded.longitude.to_f, 1e-4)
    end
  end

  test "ZERO_RESULTS marks person failed, clears coordinates, and logs ErrorLog" do
    @person.update_columns(latitude: 37.7749, longitude: -122.4194, geocoding_status: Person::GEOCODING_SUCCESS)

    result = nil
    assert_difference -> { ErrorLog.where(error_type: "geocoding-failed").count }, 1 do
      assert_no_difference -> { ActionLog.count } do
        with_fake_geocoder({ "status" => "ZERO_RESULTS", "results" => [] }) do
          result = PersonGeocoder.call(@person)
        end
      end
    end

    assert_equal :failed, result
    assert_equal Person::GEOCODING_FAILED, @person.geocoding_status
    assert_nil @person.latitude
    assert_nil @person.longitude

    reloaded = Person.find(@person.id)
    assert_equal Person::GEOCODING_FAILED, reloaded.geocoding_status
    assert_nil reloaded.latitude
    assert_nil reloaded.longitude

    error_log = ErrorLog.where(error_type: "geocoding-failed").order(:id).last
    assert_equal({ "person_id" => @person.id, "status" => "ZERO_RESULTS", "error_message" => nil }, error_log.data)
    assert_not_includes error_log.data.to_json, API_KEY
  end

  test "INVALID_REQUEST marks person failed, clears coordinates, and logs ErrorLog with error_message" do
    @person.update_columns(latitude: 37.7749, longitude: -122.4194, geocoding_status: Person::GEOCODING_SUCCESS)

    result = nil
    assert_difference -> { ErrorLog.where(error_type: "geocoding-failed").count }, 1 do
      assert_no_difference -> { ActionLog.count } do
        with_fake_geocoder({ "status" => "INVALID_REQUEST", "error_message" => "Missing address." }) do
          result = PersonGeocoder.call(@person)
        end
      end
    end

    assert_equal :failed, result
    assert_equal Person::GEOCODING_FAILED, @person.geocoding_status
    assert_nil @person.latitude
    assert_nil @person.longitude

    error_log = ErrorLog.where(error_type: "geocoding-failed").order(:id).last
    assert_equal(
      { "person_id" => @person.id, "status" => "INVALID_REQUEST", "error_message" => "Missing address." },
      error_log.data
    )
    assert_not_includes error_log.data.to_json, API_KEY
  end

  %w[REQUEST_DENIED OVER_QUERY_LIMIT OVER_DAILY_LIMIT UNKNOWN_ERROR UNEXPECTED_STATUS].each do |status|
    test "#{status} raises ServiceError, leaves person untouched, and logs ErrorLog without the API key" do
      @person.update_columns(latitude: 37.7749, longitude: -122.4194, geocoding_status: Person::GEOCODING_SUCCESS)
      answer = { "status" => status, "error_message" => "Google error for #{status}" }

      error = nil
      assert_difference -> { ErrorLog.where(error_type: "geocoding-failed").count }, 1 do
        assert_no_difference -> { ActionLog.count } do
          with_fake_geocoder(answer) do
            error = assert_raises(PersonGeocoder::ServiceError) { PersonGeocoder.call(@person) }
          end
        end
      end

      assert_includes error.message, status
      assert_not_includes error.message, API_KEY

      reloaded = Person.find(@person.id)
      assert_equal Person::GEOCODING_SUCCESS, reloaded.geocoding_status
      assert_in_delta 37.7749, reloaded.latitude.to_f, 1e-4
      assert_in_delta(-122.4194, reloaded.longitude.to_f, 1e-4)

      error_log = ErrorLog.where(error_type: "geocoding-failed").order(:id).last
      assert_equal(
        { "person_id" => @person.id, "status" => status, "error_message" => "Google error for #{status}" },
        error_log.data
      )
      assert_not_includes error_log.data.to_json, API_KEY
    end
  end

  test "non-JSON, empty, missing-status, and empty-results OK bodies raise ServiceError without touching person" do
    @person.update_columns(latitude: 37.7749, longitude: -122.4194, geocoding_status: Person::GEOCODING_SUCCESS)

    [
      "",
      "<html>502 Bad Gateway</html>",
      "{}",
      { "status" => "OK", "results" => [] },
      ok_answer(lat: 91, lng: -122.4),
      ok_answer(lat: 37.7, lng: -181),
      ok_answer(lat: "not-a-number", lng: -122.4)
    ].each do |bad_answer|
      error = nil
      assert_difference -> { ErrorLog.where(error_type: "geocoding-failed").count }, 1 do
        assert_no_difference -> { ActionLog.count } do
          with_fake_geocoder(bad_answer) do
            error = assert_raises(PersonGeocoder::ServiceError) { PersonGeocoder.call(@person) }
          end
        end
      end

      assert_not_includes error.message, API_KEY

      reloaded = Person.find(@person.id)
      assert_equal Person::GEOCODING_SUCCESS, reloaded.geocoding_status
      assert_in_delta 37.7749, reloaded.latitude.to_f, 1e-4
      assert_in_delta(-122.4194, reloaded.longitude.to_f, 1e-4)

      error_log = ErrorLog.where(error_type: "geocoding-failed").order(:id).last
      assert_equal @person.id, error_log.data["person_id"]
      assert_not_includes error_log.data.to_json, API_KEY
    end
  end

  test "OK records Current.person as ActionLog actor when signed in" do
    actor = person(:ranger_with_custom_gender)
    Current.person = actor

    with_fake_geocoder(ok_answer) do
      assert_equal :success, PersonGeocoder.call(@person)
    end

    log = ActionLog.where(event: "geocoding-success").order(:id).last
    assert_equal actor.id, log.person_id
    assert_equal @person.id, log.target_person_id
  end

  test "fetcher raising network or ServiceError raises ServiceError, leaves person untouched, and logs ErrorLog" do
    @person.update_columns(latitude: 37.7749, longitude: -122.4194, geocoding_status: Person::GEOCODING_SUCCESS)

    [
      Timeout::Error.new("execution expired"),
      SocketError.new("getaddrinfo: nodename nor servname provided"),
      Errno::ECONNREFUSED.new("connect(2)"),
      OpenSSL::SSL::SSLError.new("certificate verify failed"),
      PersonGeocoder::ServiceError.new("Geocoding request failed (HTTP 503)")
    ].each do |exception|
      error = nil
      assert_difference -> { ErrorLog.where(error_type: "geocoding-failed").count }, 1 do
        assert_no_difference -> { ActionLog.count } do
          with_fake_geocoder(exception) do
            error = assert_raises(PersonGeocoder::ServiceError) { PersonGeocoder.call(@person) }
          end
        end
      end

      assert_not_includes error.message, API_KEY

      reloaded = Person.find(@person.id)
      assert_equal Person::GEOCODING_SUCCESS, reloaded.geocoding_status
      assert_in_delta 37.7749, reloaded.latitude.to_f, 1e-4
      assert_in_delta(-122.4194, reloaded.longitude.to_f, 1e-4)

      error_log = ErrorLog.where(error_type: "geocoding-failed").order(:id).last
      assert_equal(
        { "person_id" => @person.id, "status" => nil, "error_message" => exception.message },
        error_log.data
      )
      assert_not_includes error_log.data.to_json, API_KEY
    end
  end

  test "blank address sets none, clears coordinates, skips setting and network, and logs nothing" do
    @person.update_columns(
      street1: "",
      apt: "",
      street2: "",
      city: "",
      state: "",
      zip: "",
      country: "United States",
      latitude: 37.7749,
      longitude: -122.4194,
      geocoding_status: Person::GEOCODING_SUCCESS
    )
    Setting.find!(Setting::GOOGLE_GEOCODING_API).update!(value: "")

    result = nil
    requests = nil
    assert_no_difference -> { ActionLog.count } do
      assert_no_difference -> { ErrorLog.count } do
        with_fake_geocoder(ok_answer) do |captured|
          result = PersonGeocoder.call(@person)
          requests = captured
        end
      end
    end

    assert_equal :none, result
    assert_empty requests
    assert_equal Person::GEOCODING_NONE, @person.geocoding_status
    assert_nil @person.latitude
    assert_nil @person.longitude

    reloaded = Person.find(@person.id)
    assert_equal Person::GEOCODING_NONE, reloaded.geocoding_status
    assert_nil reloaded.latitude
    assert_nil reloaded.longitude
  end

  test "blank or missing setting raises NotConfigured without calling fetcher or writing" do
    ["", nil].each do |blank_value|
      if blank_value.nil?
        Setting.where(name: Setting::GOOGLE_GEOCODING_API).delete_all
      else
        Setting.find!(Setting::GOOGLE_GEOCODING_API).update!(value: blank_value)
      end

      requests = nil
      error = nil
      assert_no_difference -> { ActionLog.count } do
        assert_no_difference -> { ErrorLog.count } do
          with_fake_geocoder(ok_answer) do |captured|
            error = assert_raises(PersonGeocoder::NotConfigured) { PersonGeocoder.call(@person) }
            requests = captured
          end
        end
      end

      assert_equal "The GoogleGeocodingAPI setting is not set.", error.message
      assert_empty requests
      assert_equal Person::GEOCODING_PENDING, Person.find(@person.id).geocoding_status
    end
  end

  test "stale address during OK skips write, skips ActionLog, and returns :stale" do
    fake = lambda do |_uri|
      Person.where(id: @person.id).update_all(city: "Oakland")
      ok_answer(lat: 37.7749, lng: -122.4194)
    end

    result = nil
    assert_no_difference -> { ActionLog.count } do
      assert_no_difference -> { ErrorLog.count } do
        with_fake_geocoder(fake) do
          result = PersonGeocoder.call(@person)
        end
      end
    end

    assert_equal :stale, result
    reloaded = Person.find(@person.id)
    assert_equal "Oakland", reloaded.city
    assert_equal Person::GEOCODING_PENDING, reloaded.geocoding_status
    assert_nil reloaded.latitude
    assert_nil reloaded.longitude
  end

  test "stale address during ZERO_RESULTS skips write, skips ErrorLog, and returns :stale" do
    @person.update_columns(latitude: 37.7749, longitude: -122.4194, geocoding_status: Person::GEOCODING_SUCCESS)

    fake = lambda do |_uri|
      Person.where(id: @person.id).update_all(city: "Oakland")
      { "status" => "ZERO_RESULTS", "results" => [] }
    end

    result = nil
    assert_no_difference -> { ErrorLog.count } do
      assert_no_difference -> { ActionLog.count } do
        with_fake_geocoder(fake) do
          result = PersonGeocoder.call(@person)
        end
      end
    end

    assert_equal :stale, result
    reloaded = Person.find(@person.id)
    assert_equal "Oakland", reloaded.city
    assert_equal Person::GEOCODING_SUCCESS, reloaded.geocoding_status
    assert_in_delta 37.7749, reloaded.latitude.to_f, 1e-4
    assert_in_delta(-122.4194, reloaded.longitude.to_f, 1e-4)
  end

  test "DEFAULT_FETCHER returns the body for HTTP 200 with a JSON body" do
    body = { "status" => "OK", "results" => [] }.to_json

    with_canned_http_response("200 OK", body) do |uri|
      assert_equal body, PersonGeocoder::DEFAULT_FETCHER.call(uri)
    end
  end

  test "DEFAULT_FETCHER returns the body for HTTP 400 with INVALID_REQUEST JSON" do
    body = { "status" => "INVALID_REQUEST", "error_message" => "Missing address.", "results" => [] }.to_json

    [body, "  \n#{body}"].each do |response_body|
      with_canned_http_response("400 Bad Request", response_body) do |uri|
        assert_equal response_body, PersonGeocoder::DEFAULT_FETCHER.call(uri)
      end
    end
  end

  test "DEFAULT_FETCHER raises ServiceError naming HTTP 400 for 400 with an HTML or empty body" do
    ["<html>Bad Request</html>", ""].each do |body|
      with_canned_http_response("400 Bad Request", body) do |uri|
        error = assert_raises(PersonGeocoder::ServiceError) { PersonGeocoder::DEFAULT_FETCHER.call(uri) }
        assert_includes error.message, "HTTP 400"
      end
    end
  end

  test "DEFAULT_FETCHER raises ServiceError naming HTTP 500 for 500 with a JSON body" do
    body = { "status" => "UNKNOWN_ERROR", "error_message" => "Server error." }.to_json

    with_canned_http_response("500 Internal Server Error", body) do |uri|
      error = assert_raises(PersonGeocoder::ServiceError) { PersonGeocoder::DEFAULT_FETCHER.call(uri) }
      assert_includes error.message, "HTTP 500"
    end
  end

  private

  def with_canned_http_response(status_line, body)
    server = TCPServer.new("127.0.0.1", 0)
    port = server.addr[1]
    thread = Thread.new do
      socket = server.accept
      begin
        while (line = socket.gets)
          break if line == "\r\n" || line == "\n"
        end
        socket.write(
          "HTTP/1.1 #{status_line}\r\n" \
          "Content-Length: #{body.bytesize}\r\n" \
          "Connection: close\r\n" \
          "\r\n" \
          "#{body}"
        )
      ensure
        socket.close
      end
    rescue IOError
      nil
    end

    yield URI("http://127.0.0.1:#{port}/maps/api/geocode/json?address=x&key=k")
  ensure
    server&.close
    thread&.join(5)
  end

  def ok_answer(lat: 37.7749295, lng: -122.4194155, location_type: "ROOFTOP", partial_match: nil, types: :omit)
    first_result = {
      "geometry" => {
        "location" => { "lat" => lat, "lng" => lng },
        "location_type" => location_type
      }
    }
    first_result["partial_match"] = partial_match unless partial_match.nil?
    first_result["types"] = types unless types == :omit

    { "status" => "OK", "results" => [first_result] }
  end
end
