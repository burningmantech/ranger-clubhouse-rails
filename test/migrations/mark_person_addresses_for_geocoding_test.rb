# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261220000002_mark_person_addresses_for_geocoding.rb")

class MarkPersonAddressesForGeocodingTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  MIGRATION = MarkPersonAddressesForGeocoding

  SUCCESS_LAT = BigDecimal("39.5296329")
  SUCCESS_LNG = BigDecimal("-119.8138027")

  setup do
    Current.reset
    @street_only = person(:active_ranger)
    @city_only = person(:ranger_with_custom_gender)
    @zip_only = person(:prospective_ranger)
    @country_only = person(:auditor_ranger)
    @succeeded = person(:echelon_ranger)
    @failed = person(:inactive_ranger)
    @already_pending = person(:retired_ranger)
  end

  teardown { Current.reset }

  test "up marks none people with only street1, only city, or only zip as pending without touching updated_at" do
    original_updated_at = Time.zone.local(2025, 1, 15, 12, 0, 0)
    configure(@street_only, street1: "123 Main St", updated_at: original_updated_at)
    configure(@city_only, city: "Reno", updated_at: original_updated_at)
    configure(@zip_only, zip: "89501", updated_at: original_updated_at)

    migrate_up

    [@street_only, @city_only, @zip_only].each do |record|
      record.reload
      assert_equal Person::GEOCODING_PENDING, record.geocoding_status
      assert_equal original_updated_at, record.updated_at
    end
  end

  test "up leaves a none person with street1, city, and zip blank but a country as none" do
    configure(@country_only, country: "United States")

    migrate_up

    assert_equal Person::GEOCODING_NONE, @country_only.reload.geocoding_status
  end

  test "up leaves success and failed people and their coordinates unchanged" do
    configure(
      @succeeded,
      street1: "100 First St",
      city: "Reno",
      zip: "89501",
      geocoding_status: Person::GEOCODING_SUCCESS,
      latitude: SUCCESS_LAT,
      longitude: SUCCESS_LNG
    )
    configure(
      @failed,
      street1: "200 Second St",
      city: "Reno",
      zip: "89501",
      geocoding_status: Person::GEOCODING_FAILED
    )

    migrate_up

    @succeeded.reload
    assert_equal Person::GEOCODING_SUCCESS, @succeeded.geocoding_status
    assert_equal SUCCESS_LAT, @succeeded.latitude
    assert_equal SUCCESS_LNG, @succeeded.longitude

    @failed.reload
    assert_equal Person::GEOCODING_FAILED, @failed.geocoding_status
    assert_nil @failed.latitude
    assert_nil @failed.longitude
  end

  test "up enqueues no GeocodePersonJob and writes no ActionLog rows" do
    configure(@street_only, street1: "123 Main St")

    assert_no_enqueued_jobs(only: GeocodePersonJob) do
      assert_no_difference("ActionLog.count") do
        migrate_up
      end
    end

    assert_equal Person::GEOCODING_PENDING, @street_only.reload.geocoding_status
  end

  test "down after up returns marked people to none and leaves success and failed alone" do
    configure(@street_only, street1: "123 Main St")
    configure(@city_only, city: "Reno")
    configure(@zip_only, zip: "89501")
    configure(@country_only, country: "United States")
    configure(
      @succeeded,
      street1: "100 First St",
      city: "Reno",
      zip: "89501",
      geocoding_status: Person::GEOCODING_SUCCESS,
      latitude: SUCCESS_LAT,
      longitude: SUCCESS_LNG
    )
    configure(
      @failed,
      street1: "200 Second St",
      geocoding_status: Person::GEOCODING_FAILED
    )

    migrate_up
    assert_equal [Person::GEOCODING_PENDING] * 3, [@street_only, @city_only, @zip_only].map { it.reload.geocoding_status }

    migrate_down

    [@street_only, @city_only, @zip_only, @country_only].each do |record|
      assert_equal Person::GEOCODING_NONE, record.reload.geocoding_status
    end

    @succeeded.reload
    assert_equal Person::GEOCODING_SUCCESS, @succeeded.geocoding_status
    assert_equal SUCCESS_LAT, @succeeded.latitude
    assert_equal SUCCESS_LNG, @succeeded.longitude

    @failed.reload
    assert_equal Person::GEOCODING_FAILED, @failed.geocoding_status
    assert_nil @failed.latitude
    assert_nil @failed.longitude
  end

  test "running up twice equals running it once" do
    configure(@street_only, street1: "123 Main St")
    configure(@city_only, city: "Reno")
    configure(@zip_only, zip: "89501")
    configure(@country_only, country: "United States")
    configure(
      @succeeded,
      street1: "100 First St",
      geocoding_status: Person::GEOCODING_SUCCESS,
      latitude: SUCCESS_LAT,
      longitude: SUCCESS_LNG
    )
    configure(@failed, street1: "200 Second St", geocoding_status: Person::GEOCODING_FAILED)
    configure(@already_pending, street1: "300 Third St", geocoding_status: Person::GEOCODING_PENDING)

    migrate_up
    after_first = snapshot

    migrate_up
    after_second = snapshot

    assert_equal after_first, after_second
    assert_equal Person::GEOCODING_PENDING, @already_pending.reload.geocoding_status
  end

  private

  def migrate_up
    MIGRATION.new.up
  end

  def migrate_down
    MIGRATION.new.down
  end

  def configure(record, **attrs)
    defaults = {
      street1: "",
      street2: "",
      apt: "",
      city: "",
      state: "",
      zip: "",
      country: "",
      latitude: nil,
      longitude: nil,
      geocoding_status: Person::GEOCODING_NONE
    }
    record.update_columns(defaults.merge(attrs))
  end

  def snapshot
    Person.order(:id).pluck(:id, :geocoding_status, :latitude, :longitude, :updated_at)
  end
end
