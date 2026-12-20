# frozen_string_literal: true

require "test_helper"

class GeocodePendingJobTest < ActiveSupport::TestCase
  include GeocoderTestHelper

  API_KEY = "test-key"

  setup do
    Person.update_all(geocoding_status: Person::GEOCODING_NONE, latitude: nil, longitude: nil)
    Setting.find!(Setting::GOOGLE_GEOCODING_API).update!(value: API_KEY)
    Current.reset
  end

  teardown do
    Current.reset
  end

  test "returns at once with no person query and zero requests when the API key is blank" do
    pending_person = mark_pending(person(:active_ranger)).first
    Setting.find!(Setting::GOOGLE_GEOCODING_API).update!(value: "")

    person_queries = []
    callback = lambda do |_name, _start, _finish, _id, payload|
      person_queries << payload[:sql] if payload[:sql].include?("`person`") && payload[:name] != "SCHEMA"
    end

    requests = nil
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
      with_fake_geocoder(ok_answer) do |captured|
        GeocodePendingJob.perform_now
        requests = captured
      end
    end

    assert_empty requests
    assert_empty person_queries
    assert_equal Person::GEOCODING_PENDING, pending_person.reload.geocoding_status
  end

  test "geocodes pending people and ignores success, none, and failed people" do
    pending_people = mark_pending(
      person(:active_ranger),
      person(:ranger_with_custom_gender),
      person(:prospective_ranger)
    )
    success_person = person(:auditor_ranger)
    none_person = person(:echelon_ranger)
    failed_person = person(:inactive_ranger)

    success_person.update_columns(latitude: 40.7864, longitude: -119.2065, geocoding_status: Person::GEOCODING_SUCCESS)
    none_person.update_columns(geocoding_status: Person::GEOCODING_NONE)
    failed_person.update_columns(geocoding_status: Person::GEOCODING_FAILED)

    requests = nil
    with_fake_geocoder(ok_answer) do |captured|
      GeocodePendingJob.perform_now
      requests = captured
    end

    assert_equal 3, requests.size
    pending_people.each do |subject|
      assert_equal Person::GEOCODING_SUCCESS, subject.reload.geocoding_status
    end
    assert_equal Person::GEOCODING_SUCCESS, success_person.reload.geocoding_status
    assert_in_delta 40.7864, success_person.latitude.to_f, 1e-4
    assert_equal Person::GEOCODING_NONE, none_person.reload.geocoding_status
    assert_equal Person::GEOCODING_FAILED, failed_person.reload.geocoding_status
  end

  test "asks about at most BATCH_SIZE people per run, lowest id first" do
    pending_people = mark_pending(
      person(:active_ranger),
      person(:ranger_with_custom_gender),
      person(:prospective_ranger),
      person(:auditor_ranger)
    ).sort_by(&:id)

    requests = nil
    with_fake_geocoder(ok_answer) do |captured|
      GeocodePendingJob.perform_now(limit: 2)
      requests = captured
    end

    assert_equal 2, requests.size
    assert_equal Person::GEOCODING_SUCCESS, pending_people[0].reload.geocoding_status
    assert_equal Person::GEOCODING_SUCCESS, pending_people[1].reload.geocoding_status
    assert_equal Person::GEOCODING_PENDING, pending_people[2].reload.geocoding_status
    assert_equal Person::GEOCODING_PENDING, pending_people[3].reload.geocoding_status
  end

  test "stops after MAX_SERVICE_ERRORS without raising and leaves all pending" do
    pending_people = mark_pending(
      person(:active_ranger),
      person(:ranger_with_custom_gender),
      person(:prospective_ranger),
      person(:auditor_ranger),
      person(:echelon_ranger)
    )
    denied = { "status" => "REQUEST_DENIED", "error_message" => "API key invalid" }

    requests = nil
    with_fake_geocoder(denied) do |captured|
      assert_nothing_raised do
        GeocodePendingJob.perform_now
      end
      requests = captured
    end

    assert_equal GeocodePendingJob::MAX_SERVICE_ERRORS, requests.size
    pending_people.each do |subject|
      assert_equal Person::GEOCODING_PENDING, subject.reload.geocoding_status
    end
  end

  test "continues past a single ServiceError and geocodes the remaining pending people" do
    pending_people = mark_pending(
      person(:active_ranger),
      person(:ranger_with_custom_gender),
      person(:prospective_ranger)
    ).sort_by(&:id)

    call_count = 0
    fake = lambda do |_uri|
      call_count += 1
      if call_count == 1
        { "status" => "REQUEST_DENIED", "error_message" => "Transient error" }
      else
        ok_answer
      end
    end

    requests = nil
    with_fake_geocoder(fake) do |captured|
      assert_nothing_raised do
        GeocodePendingJob.perform_now
      end
      requests = captured
    end

    assert_equal 3, requests.size
    assert_equal Person::GEOCODING_PENDING, pending_people[0].reload.geocoding_status
    assert_equal Person::GEOCODING_SUCCESS, pending_people[1].reload.geocoding_status
    assert_equal Person::GEOCODING_SUCCESS, pending_people[2].reload.geocoding_status
  end

  test "skips a person who stops being pending between the id read and their turn" do
    first, second = mark_pending(
      person(:active_ranger),
      person(:ranger_with_custom_gender)
    ).sort_by(&:id)

    fake = lambda do |_uri|
      second.update_columns(
        latitude: 40.7864,
        longitude: -119.2065,
        geocoding_status: Person::GEOCODING_SUCCESS
      )
      ok_answer
    end

    requests = nil
    with_fake_geocoder(fake) do |captured|
      GeocodePendingJob.perform_now
      requests = captured
    end

    assert_equal 1, requests.size
    assert_equal Person::GEOCODING_SUCCESS, first.reload.geocoding_status
    assert_equal Person::GEOCODING_SUCCESS, second.reload.geocoding_status
    assert_in_delta 40.7864, second.latitude.to_f, 1e-4
  end

  private

  def mark_pending(*people)
    people.each_with_index do |subject, index|
      subject.update_columns(
        street1: "#{100 + index} Main St",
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
    end
    people
  end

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
