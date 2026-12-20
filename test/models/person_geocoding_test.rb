# frozen_string_literal: true

require "test_helper"

class PersonGeocodingTest < ActiveSupport::TestCase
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
end
