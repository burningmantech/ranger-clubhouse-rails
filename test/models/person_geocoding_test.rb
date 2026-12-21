# frozen_string_literal: true

require "test_helper"

class PersonGeocodingTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include PersonTestFactory

  setup do
    Current.reset
  end

  teardown do
    Current.reset
  end

  test "a new person defaults to geocoding_status none and nil coordinates" do
    subject = Person.new

    assert_equal Person::GEOCODING_NONE, subject.geocoding_status
    assert_nil subject.latitude
    assert_nil subject.longitude
  end

  test "accepts every defined geocoding status" do
    subject = person(:active_ranger)

    [
      Person::GEOCODING_NONE,
      Person::GEOCODING_PENDING,
      Person::GEOCODING_SUCCESS,
      Person::GEOCODING_FAILED
    ].each do |status|
      subject.geocoding_status = status

      assert subject.valid?, "#{status.inspect} should be valid: #{subject.errors.full_messages.join(", ")}"
    end
  end

  test "rejects unknown, nil, and blank geocoding_status values" do
    subject = person(:active_ranger)

    ["done", nil, ""].each do |status|
      subject.geocoding_status = status

      assert_not subject.valid?, "#{status.inspect} should be invalid"
      assert_predicate subject.errors[:geocoding_status], :any?,
                       "expected an error on geocoding_status for #{status.inspect}"
    end
  end

  test "accepts nil and boundary coordinate values" do
    subject = person(:active_ranger)

    [
      [nil, nil],
      [90, 180],
      [-90, -180],
      [0, 0],
      [37.7749295, -122.4194155]
    ].each do |lat, lng|
      subject.latitude = lat
      subject.longitude = lng

      assert subject.valid?, "(#{lat.inspect}, #{lng.inspect}) should be valid: #{subject.errors.full_messages.join(", ")}"
    end
  end

  test "rejects out-of-range and non-numeric latitude values" do
    subject = person(:active_ranger)

    [90.0000001, -91, "abc"].each do |lat|
      subject.latitude = lat

      assert_not subject.valid?, "latitude #{lat.inspect} should be invalid"
      assert_predicate subject.errors[:latitude], :any?,
                       "expected an error on latitude for #{lat.inspect}"
    end
  end

  test "rejects out-of-range and non-numeric longitude values" do
    subject = person(:active_ranger)

    [180.5, -181, "abc"].each do |lng|
      subject.longitude = lng

      assert_not subject.valid?, "longitude #{lng.inspect} should be invalid"
      assert_predicate subject.errors[:longitude], :any?,
                       "expected an error on longitude for #{lng.inspect}"
    end
  end

  test "rejects latitude without longitude with an error on longitude" do
    subject = person(:active_ranger)
    subject.geocoding_status = Person::GEOCODING_SUCCESS
    subject.latitude = 40.5
    subject.longitude = nil

    assert_not subject.valid?
    assert_predicate subject.errors[:longitude], :any?
    assert_empty subject.errors[:latitude]
    assert_empty subject.errors[:geocoding_status]
  end

  test "rejects longitude without latitude with an error on latitude" do
    subject = person(:active_ranger)
    subject.geocoding_status = Person::GEOCODING_SUCCESS
    subject.latitude = nil
    subject.longitude = -119.2

    assert_not subject.valid?
    assert_predicate subject.errors[:latitude], :any?
    assert_empty subject.errors[:longitude]
    assert_empty subject.errors[:geocoding_status]
  end

  test "rejects coordinates when geocoding_status is pending with an error explaining why" do
    subject = person(:active_ranger)
    subject.geocoding_status = Person::GEOCODING_PENDING
    subject.latitude = 40.5
    subject.longitude = -119.2

    assert_not subject.valid?
    assert_predicate subject.errors[:geocoding_status], :any?
    assert_match(/replace/i, subject.errors[:geocoding_status].first)
    assert_empty subject.errors[:latitude]
    assert_empty subject.errors[:longitude]
  end

  test "accepts coordinates with success, failed, or none status" do
    subject = person(:active_ranger)
    subject.latitude = 40.5
    subject.longitude = -119.2

    [Person::GEOCODING_SUCCESS, Person::GEOCODING_FAILED, Person::GEOCODING_NONE].each do |status|
      subject.geocoding_status = status

      assert subject.valid?, "coordinates with #{status.inspect} should be valid: #{subject.errors.full_messages.join(" ")}"
    end
  end

  test "accepts blank coordinates with every status" do
    subject = person(:active_ranger)
    subject.latitude = nil
    subject.longitude = nil

    Person::GEOCODING_STATUSES.each do |status|
      subject.geocoding_status = status

      assert subject.valid?, "blank coordinates with #{status.inspect} should be valid: #{subject.errors.full_messages.join(" ")}"
    end
  end

  test "geocoding_address formats a full address with street1 and apt joined by a space" do
    subject = Person.new(
      street1: "456 Oak Ave",
      apt: "Apt 2B",
      street2: "Suite 100",
      city: "Portland",
      state: "Oregon",
      zip: "97201",
      country: "United States"
    )

    assert_equal "456 Oak Ave Apt 2B, Suite 100, Portland, Oregon, 97201, United States", subject.geocoding_address
  end

  test "geocoding_address leaves out blank apt and street2" do
    subject = Person.new(
      street1: "123 Main St",
      apt: "",
      street2: "   ",
      city: "San Francisco",
      state: "California",
      zip: "94102",
      country: "United States"
    )

    assert_equal "123 Main St, San Francisco, California, 94102, United States", subject.geocoding_address
  end

  test "geocoding_address returns empty string when street1, city and zip are all blank" do
    subject = Person.new(
      street1: "",
      apt: "",
      street2: "",
      city: "",
      state: "",
      zip: "",
      country: "United States"
    )

    assert_equal "", subject.geocoding_address
  end

  test "changing city clears coordinates, marks pending, and enqueues GeocodePersonJob" do
    subject = person(:active_ranger)
    subject.update_columns(
      latitude: 37.7749,
      longitude: -122.4194,
      geocoding_status: Person::GEOCODING_SUCCESS
    )

    assert_enqueued_jobs 1, only: GeocodePersonJob do
      assert_enqueued_with(job: GeocodePersonJob, args: [subject.id]) do
        subject.city = "Oakland"
        subject.save!
      end
    end

    subject.reload
    assert_equal Person::GEOCODING_PENDING, subject.geocoding_status
    assert_nil subject.latitude
    assert_nil subject.longitude
  end

  test "each of the seven address fields alone triggers pending and enqueues a job" do
    changes = {
      street1: "456 Oak Ave",
      street2: "Suite 200",
      apt: "Apt 4C",
      city: "Oakland",
      state: "Nevada",
      zip: "94607",
      country: "Canada"
    }
    assert_equal Person::GEOCODING_ADDRESS_FIELDS.sort, changes.keys.map(&:to_s).sort

    changes.each do |field, value|
      subject = person(:active_ranger)
      subject.update_columns(
        street1: "123 Main St",
        street2: "",
        apt: "",
        city: "San Francisco",
        state: "California",
        zip: "94102",
        country: "United States",
        latitude: 37.7749,
        longitude: -122.4194,
        geocoding_status: Person::GEOCODING_SUCCESS
      )
      subject.reload

      clear_enqueued_jobs
      assert_enqueued_jobs 1, only: GeocodePersonJob do
        assert_enqueued_with(job: GeocodePersonJob, args: [subject.id]) do
          subject.public_send(:"#{field}=", value)
          subject.save!
        end
      end

      subject.reload
      assert_equal Person::GEOCODING_PENDING, subject.geocoding_status, "expected #{field} change to mark pending"
      assert_nil subject.latitude, "expected #{field} change to clear latitude"
      assert_nil subject.longitude, "expected #{field} change to clear longitude"
    end
  end

  test "changing coordinates, geocoding_status, or an unrelated column does not reset or enqueue" do
    subject = person(:active_ranger)
    subject.update_columns(
      latitude: 37.7749,
      longitude: -122.4194,
      geocoding_status: Person::GEOCODING_SUCCESS
    )
    subject.reload

    assert_no_enqueued_jobs only: GeocodePersonJob do
      subject.update!(camp_location: "New Camp, 4:30 & B")
    end
    subject.reload
    assert_equal Person::GEOCODING_SUCCESS, subject.geocoding_status
    assert_in_delta 37.7749, subject.latitude.to_f, 1e-4
    assert_in_delta(-122.4194, subject.longitude.to_f, 1e-4)

    assert_no_enqueued_jobs only: GeocodePersonJob do
      subject.update!(latitude: 40.7864, longitude: -119.2065, geocoding_status: Person::GEOCODING_FAILED)
    end
    subject.reload
    assert_equal Person::GEOCODING_FAILED, subject.geocoding_status
    assert_in_delta 40.7864, subject.latitude.to_f, 1e-4
    assert_in_delta(-119.2065, subject.longitude.to_f, 1e-4)
  end

  test "blanking street1, city and zip marks none, clears coordinates, and enqueues nothing" do
    subject = person(:retired_ranger)
    subject.update_columns(
      street1: "123 Main St",
      city: "San Francisco",
      zip: "94102",
      country: "United States",
      latitude: 37.7749,
      longitude: -122.4194,
      geocoding_status: Person::GEOCODING_SUCCESS
    )
    subject.reload

    assert_no_enqueued_jobs only: GeocodePersonJob do
      subject.update!(street1: "", city: "", zip: "")
    end

    subject.reload
    assert_equal Person::GEOCODING_NONE, subject.geocoding_status
    assert_nil subject.latitude
    assert_nil subject.longitude
  end

  test "creating a person with no address sets status none and enqueues nothing" do
    created = nil
    assert_no_enqueued_jobs only: GeocodePersonJob do
      created = create_person(
        "NoAddressPerson",
        status: Person::RETIRED,
        street1: "",
        city: "",
        state: "",
        zip: "",
        country: ""
      )
    end

    created.reload
    assert_equal Person::GEOCODING_NONE, created.geocoding_status
    assert_nil created.latitude
    assert_nil created.longitude
  end

  test "creating a person with an address marks pending and enqueues GeocodePersonJob" do
    created = nil
    assert_enqueued_jobs 1, only: GeocodePersonJob do
      created = create_person("NewAddressPerson")
    end

    created.reload
    assert_equal Person::GEOCODING_PENDING, created.geocoding_status
    assert_enqueued_with(job: GeocodePersonJob, args: [created.id])
  end

  test "two address saves inside one transaction enqueue GeocodePersonJob after commit" do
    subject = person(:active_ranger)
    subject.update_columns(
      latitude: 37.7749,
      longitude: -122.4194,
      geocoding_status: Person::GEOCODING_SUCCESS
    )
    subject.reload

    Person.transaction do
      subject.update!(city: "Oakland")
      subject.update!(state: "Oregon")
    end

    enqueued = enqueued_jobs.select { |job| job["job_class"] == "GeocodePersonJob" }
    assert_operator enqueued.size, :>=, 1
    assert_equal [subject.id], enqueued.first["arguments"]
  end

  test "an address save followed by a non-address save inside one transaction still enqueues" do
    subject = person(:active_ranger)
    subject.update_columns(
      latitude: 37.7749,
      longitude: -122.4194,
      geocoding_status: Person::GEOCODING_SUCCESS
    )
    subject.reload

    assert_enqueued_with(job: GeocodePersonJob, args: [subject.id]) do
      Person.transaction do
        subject.update!(city: "Oakland")
        subject.update!(camp_location: "New Camp, 9:00 & C")
      end
    end
  end

  # Stands in for a queue that cannot be written to.
  class UnreachableQueue
    def enqueue(*) = raise(ActiveRecord::StatementInvalid, "the queue is unreachable")
    def enqueue_at(*) = raise(ActiveRecord::StatementInvalid, "the queue is unreachable")
  end

  test "an address save stands, and stays pending, when the job cannot be queued" do
    subject = person(:active_ranger)
    previous = ActiveJob::Base.queue_adapter
    begin
      ActiveJob::Base.queue_adapter = UnreachableQueue.new
      subject.update!(city: "Gerlach")
    ensure
      ActiveJob::Base.queue_adapter = previous
    end

    assert_equal ["Gerlach", Person::GEOCODING_PENDING], subject.reload.values_at(:city, :geocoding_status)
  end
end
