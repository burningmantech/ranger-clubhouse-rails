# frozen_string_literal: true

require "test_helper"

class GeocodePersonJobTest < ActiveSupport::TestCase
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

  test "geocodes a pending person and stores coordinates on OK" do
    answer = ok_answer(lat: 37.7749295, lng: -122.4194155)

    requests = nil
    with_fake_geocoder(answer) do |captured|
      GeocodePersonJob.perform_now(@person.id)
      requests = captured
    end

    assert_equal 1, requests.size
    @person.reload
    assert_equal Person::GEOCODING_SUCCESS, @person.geocoding_status
    assert_in_delta 37.7749295, @person.latitude.to_f, 1e-7
    assert_in_delta(-122.4194155, @person.longitude.to_f, 1e-7)
  end

  test "skips a person whose geocoding_status is success or none" do
    [Person::GEOCODING_SUCCESS, Person::GEOCODING_NONE].each do |status|
      @person.update_columns(geocoding_status: status)

      requests = nil
      with_fake_geocoder(ok_answer) do |captured|
        GeocodePersonJob.perform_now(@person.id)
        requests = captured
      end

      assert_empty requests, "expected zero requests for status #{status}"
      assert_equal status, @person.reload.geocoding_status
    end
  end

  test "returns quietly when the person id does not exist" do
    requests = nil
    with_fake_geocoder(ok_answer) do |captured|
      assert_nothing_raised do
        GeocodePersonJob.perform_now(0)
      end
      requests = captured
    end

    assert_empty requests
  end

  test "leaves person pending and makes zero requests when the API key is blank" do
    Setting.find!(Setting::GOOGLE_GEOCODING_API).update!(value: "")

    requests = nil
    with_fake_geocoder(ok_answer) do |captured|
      assert_nothing_raised do
        GeocodePersonJob.perform_now(@person.id)
      end
      requests = captured
    end

    assert_empty requests
    assert_equal Person::GEOCODING_PENDING, @person.reload.geocoding_status
  end

  test "leaves person pending without raising on REQUEST_DENIED" do
    answer = { "status" => "REQUEST_DENIED", "error_message" => "API key invalid" }

    requests = nil
    with_fake_geocoder(answer) do |captured|
      assert_nothing_raised do
        GeocodePersonJob.perform_now(@person.id)
      end
      requests = captured
    end

    assert_equal 1, requests.size
    assert_equal Person::GEOCODING_PENDING, @person.reload.geocoding_status
  end

  private

  def ok_answer(lat: 37.7749295, lng: -122.4194155)
    {
      "status" => "OK",
      "results" => [
        {
          "geometry" => {
            "location" => { "lat" => lat, "lng" => lng },
            "location_type" => "ROOFTOP"
          }
        }
      ]
    }
  end
end
