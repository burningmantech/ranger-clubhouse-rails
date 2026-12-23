# frozen_string_literal: true

require "test_helper"

class PeopleLocationMapReportTest < ActiveSupport::TestCase
  setup do
    # Start from a clean coordinate slate so only people placed by each test
    # appear as mapped.
    Person.update_all(latitude: nil, longitude: nil, geocoding_status: Person::GEOCODING_NONE)

    @active = person(:active_ranger)
    @second_active = person(:ranger_with_custom_gender)
    @third_active = person(:plate_collision_ranger)
    @prospective = person(:prospective_ranger)
    @alpha = person(:alpha_ranger)
    @inactive = person(:inactive_ranger)
    @retired = person(:retired_ranger)
    @deceased = person(:deceased_ranger)
    @auditor = person(:auditor_ranger)
    @echelon = person(:echelon_ranger)
  end

  # Sets address through update! (which resets geocoding fields) and then writes
  # coordinates directly, matching how GeocodePersonJob populates them. Everyone
  # placed is active, the default filter, unless a test names another status.
  def place(subject, country:, state: "", city: "", lat: nil, lng: nil, status: Person::ACTIVE)
    subject.update!(country:, state:, city:)
    subject.update_column(:status, status)
    if lat && lng
      subject.update_columns(latitude: lat, longitude: lng,
                             geocoding_status: Person::GEOCODING_SUCCESS)
    end
    subject
  end

  # The people a filter leaves on the map, each placed in a city of their own.
  def mapped_cities(**filters)
    PeopleLocationMapReport.execute(PeopleLocationMapReport.filters(within: 10, **filters))
                           .areas.map { |area| area.label.split(",").first }.sort
  end

  def create_training(title, id: nil, active: true, type: Position::TYPE_TRAINING)
    Position.create!(id:, title:, type:, active:)
  end

  def sign_up(person, position, verdict: nil, year: Current.year, active: true)
    slot = Slot.create!(position:, max: 10, active:, description: "#{position.title} session",
                        begins: Time.zone.local(year, 5, 10, 9), ends: Time.zone.local(year, 5, 10, 17))
    PersonSlot.create!(person:, slot:)
    TraineeStatus.create!(person:, slot:, status: verdict) if verdict
  end

  # ---------------------------------------------------------------- regions

  test "every US state code is in exactly one US region" do
    expected = CountryStateHelper::US_STATE_OPTIONS.map(&:last)
    assigned = PeopleLocationMapReport::REGIONS.fetch("US").values.flatten

    assert_equal expected.sort, assigned.sort
    assert_equal assigned.uniq.size, assigned.size
  end

  test "every Canadian province code is in exactly one CA region" do
    expected = CountryStateHelper::CANADIAN_PROVINCES_OPTIONS.map(&:last)
    assigned = PeopleLocationMapReport::REGIONS.fetch("CA").values.flatten

    assert_equal expected.sort, assigned.sort
    assert_equal assigned.uniq.size, assigned.size
  end

  # ---------------------------------------------------------------- filters

  test "country filter narrows to people in that country" do
    place(@active, country: "US", state: "CA", city: "San Francisco", lat: 37.77, lng: -122.42)
    place(@second_active, country: "GB", state: "", city: "London", lat: 51.51, lng: -0.13)

    filters = PeopleLocationMapReport.filters(country: "GB")
    result = PeopleLocationMapReport.execute(filters)

    assert_equal 1, result.mapped
    assert_equal ["London"], result.areas.map(&:label)
  end

  test "region filter narrows to states in that region" do
    place(@active, country: "US", state: "CA", city: "San Francisco", lat: 37.77, lng: -122.42)
    place(@second_active, country: "US", state: "OR", city: "Portland", lat: 45.52, lng: -122.68)
    place(@third_active, country: "US", state: "NY", city: "New York", lat: 40.71, lng: -74.01)

    filters = PeopleLocationMapReport.filters(country: "US", region: "Pacific")
    result = PeopleLocationMapReport.execute(filters)

    assert_equal 2, result.mapped
    assert_equal ["Portland, OR", "San Francisco, CA"], result.areas.map(&:label)
  end

  test "state filter narrows to people in that state" do
    place(@active, country: "US", state: "CA", city: "San Francisco", lat: 37.77, lng: -122.42)
    place(@second_active, country: "US", state: "NV", city: "Reno", lat: 39.53, lng: -119.81)

    filters = PeopleLocationMapReport.filters(country: "US", state: "NV")
    result = PeopleLocationMapReport.execute(filters)

    assert_equal 1, result.mapped
    assert_equal ["Reno, NV"], result.areas.map(&:label)
  end

  test "the default counts active people only and custom statuses override" do
    place(@active, country: "US", state: "CA", city: "San Francisco", lat: 37.77, lng: -122.42)
    place(@inactive, country: "US", state: "WA", city: "Seattle", lat: 47.61, lng: -122.33, status: Person::INACTIVE)
    place(@deceased, country: "US", state: "NV", city: "Reno", lat: 39.53, lng: -119.81, status: Person::DECEASED)

    default_result = PeopleLocationMapReport.execute(PeopleLocationMapReport.filters(country: "US"))

    assert_equal ["San Francisco, CA"], default_result.areas.map(&:label)

    deceased_filters = PeopleLocationMapReport.filters(country: "US", statuses: [Person::DECEASED])
    deceased_result = PeopleLocationMapReport.execute(deceased_filters)

    assert_equal ["Reno, NV"], deceased_result.areas.map(&:label)
  end

  test "WA, NT, and region require a country and narrow only when a country is chosen" do
    place(@active, country: "US", state: "WA", city: "Seattle", lat: 47.61, lng: -122.33)
    place(@second_active, country: "AU", state: "WA", city: "Perth", lat: -31.95, lng: 115.86)
    place(@third_active, country: "CA", state: "NT", city: "Yellowknife", lat: 62.45, lng: -114.37)
    place(@retired, country: "AU", state: "NT", city: "Darwin", lat: -12.46, lng: 130.84)

    region_without_country = PeopleLocationMapReport.filters(region: "Pacific")
    assert_nil region_without_country.region
    assert_equal 4, PeopleLocationMapReport.execute(region_without_country).mapped

    wa_without_country = PeopleLocationMapReport.filters(state: "WA")
    assert_nil wa_without_country.state
    assert_equal 4, PeopleLocationMapReport.execute(wa_without_country).mapped

    nt_without_country = PeopleLocationMapReport.filters(state: "NT")
    assert_nil nt_without_country.state
    assert_equal 4, PeopleLocationMapReport.execute(nt_without_country).mapped

    us_wa = PeopleLocationMapReport.execute(PeopleLocationMapReport.filters(country: "US", state: "WA"))
    assert_equal ["Seattle, WA"], us_wa.areas.map(&:label)

    au_wa = PeopleLocationMapReport.execute(PeopleLocationMapReport.filters(country: "AU", state: "WA"))
    assert_equal ["Perth, WA"], au_wa.areas.map(&:label)

    ca_nt = PeopleLocationMapReport.execute(PeopleLocationMapReport.filters(country: "CA", state: "NT"))
    assert_equal ["Yellowknife, NT"], ca_nt.areas.map(&:label)

    au_nt = PeopleLocationMapReport.execute(PeopleLocationMapReport.filters(country: "AU", state: "NT"))
    assert_equal ["Darwin, NT"], au_nt.areas.map(&:label)
  end

  test "changing country drops state and region carried over from for_country" do
    place(@active, country: "US", state: "WA", city: "Seattle", lat: 47.61, lng: -122.33)
    place(@second_active, country: "AU", state: "WA", city: "Perth", lat: -31.95, lng: 115.86)
    place(@third_active, country: "AU", state: "NSW", city: "Sydney", lat: -33.87, lng: 151.21)
    place(@prospective, country: "CA", state: "NT", city: "Yellowknife", lat: 62.45, lng: -114.37)
    place(@retired, country: "AU", state: "NT", city: "Darwin", lat: -12.46, lng: 130.84)

    assert_not_includes PeopleLocationMapReport::Filters.members, :for_country

    # WA shared by US and AU: switching US -> AU drops WA so all of Australia is returned.
    switched_wa = PeopleLocationMapReport.filters(country: "AU", state: "WA", for_country: "US")
    assert_equal "AU", switched_wa.country
    assert_nil switched_wa.state
    assert_equal ["Darwin, NT", "Perth, WA", "Sydney, NSW"],
                 PeopleLocationMapReport.execute(switched_wa).areas.map(&:label)

    # Same country or absent for_country keeps WA.
    assert_equal "WA", PeopleLocationMapReport.filters(country: "AU", state: "WA", for_country: "AU").state
    assert_equal "WA", PeopleLocationMapReport.filters(country: "AU", state: "WA").state

    # NT shared by CA and AU: switching either way drops NT; matching or absent keeps NT.
    assert_nil PeopleLocationMapReport.filters(country: "AU", state: "NT", for_country: "CA").state
    assert_nil PeopleLocationMapReport.filters(country: "CA", state: "NT", for_country: "AU").state
    assert_equal "NT", PeopleLocationMapReport.filters(country: "AU", state: "NT", for_country: "AU").state
    assert_equal "NT", PeopleLocationMapReport.filters(country: "CA", state: "NT", for_country: "CA").state
    assert_equal "NT", PeopleLocationMapReport.filters(country: "AU", state: "NT").state

    # Region is dropped when for_country differs, kept when equal or absent.
    switched_region = PeopleLocationMapReport.filters(country: "US", region: "Pacific", for_country: "CA")
    assert_equal "US", switched_region.country
    assert_nil switched_region.region
    assert_equal "Pacific", PeopleLocationMapReport.filters(country: "US", region: "Pacific", for_country: "US").region
    assert_equal "Pacific", PeopleLocationMapReport.filters(country: "US", region: "Pacific").region

    # Blank or unknown submitted country with for_country set still drops region and state.
    ["", "ZZ", nil].each do |submitted_country|
      cleared = PeopleLocationMapReport.filters(
        country: submitted_country, region: "Pacific", state: "WA", for_country: "US"
      )
      assert_nil cleared.country
      assert_nil cleared.region
      assert_nil cleared.state
    end
  end

  test "blank or non-String for_country is ignored and keeps state and region" do
    place(@active, country: "US", state: "CA", city: "San Francisco", lat: 37.77, lng: -122.42)
    place(@second_active, country: "AU", state: "WA", city: "Perth", lat: -31.95, lng: 115.86)

    [nil, "", "   ", ["US"], { a: "US" }].each do |ignored|
      au_filters = PeopleLocationMapReport.filters(country: "AU", state: "WA", for_country: ignored)
      assert_equal "WA", au_filters.state

      us_filters = PeopleLocationMapReport.filters(country: "US", region: "Pacific", for_country: ignored)
      assert_equal "Pacific", us_filters.region
    end
  end

  test "a valid state wins over a region and drops the region from Filters" do
    place(@active, country: "US", state: "NV", city: "Reno", lat: 39.53, lng: -119.81)
    place(@second_active, country: "US", state: "CA", city: "San Francisco", lat: 37.77, lng: -122.42)

    filters = PeopleLocationMapReport.filters(country: "US", region: "Pacific", state: "NV")

    assert_equal "NV", filters.state
    assert_nil filters.region

    result = PeopleLocationMapReport.execute(filters)
    assert_equal ["Reno, NV"], result.areas.map(&:label)
  end

  test "empty, scalar, or all-unknown statuses fall back to active, and known ones keep ALL_STATUSES order" do
    expected = [Person::ACTIVE]

    assert_equal expected, PeopleLocationMapReport.filters(statuses: nil).statuses
    assert_equal expected, PeopleLocationMapReport.filters(statuses: []).statuses
    assert_equal expected, PeopleLocationMapReport.filters(statuses: "retired").statuses
    assert_equal expected, PeopleLocationMapReport.filters(statuses: ["bogus"]).statuses

    mixed = PeopleLocationMapReport.filters(statuses: ["retired", "bogus", "active"]).statuses
    assert_equal ["active", "retired"], mixed
  end

  test "invalid within falls back to default 50 miles" do
    assert_equal 50, PeopleLocationMapReport.filters(within: nil).within
    assert_equal 50, PeopleLocationMapReport.filters(within: "999").within
    assert_equal 50, PeopleLocationMapReport.filters(within: "25abc").within
    assert_equal 25, PeopleLocationMapReport.filters(within: "25").within
    assert_equal 100, PeopleLocationMapReport.filters(within: 100).within
  end

  # ---------------------------------------------------------------- years of rangering

  test "years of rangering counts the array, 10 takes everyone above it, and anything but an array is zero" do
    place(@active, country: "US", state: "CA", city: "One", lat: 37.0, lng: -122.0)
    place(@second_active, country: "US", state: "CA", city: "Ten", lat: 38.0, lng: -122.0)
    place(@third_active, country: "US", state: "CA", city: "Twelve", lat: 39.0, lng: -122.0)
    place(@prospective, country: "US", state: "CA", city: "Empty", lat: 40.0, lng: -122.0)
    place(@alpha, country: "US", state: "CA", city: "Null", lat: 41.0, lng: -122.0)
    @active.update_column(:years_as_ranger, [2024])
    @second_active.update_column(:years_as_ranger, (2010..2019).to_a)
    @third_active.update_column(:years_as_ranger, (2008..2019).to_a)
    @prospective.update_column(:years_as_ranger, [])
    Person.where(id: @alpha.id).update_all("years_as_ranger = NULL")

    assert_equal ["Empty", "Null"], mapped_cities(years: "0")
    assert_equal ["One"], mapped_cities(years: "1")
    assert_empty mapped_cities(years: "9")
    assert_equal ["Ten", "Twelve"], mapped_cities(years: "10")
    assert_equal 5, mapped_cities.size
  end

  test "years outside the choices are no filter" do
    [nil, "", "11", "-1", "1abc", ["1"]].each do |years|
      assert_nil PeopleLocationMapReport.filters(years:).years, years.inspect
    end
  end

  # ---------------------------------------------------------------- training

  test "the training choices are In-Person Training, then the other active training positions by title" do
    create_training("Training", id: Position::TRAINING)
    create_training("Sandman Training")
    create_training("Green Dot Training")
    create_training("Retired Training", active: false)
    create_training("Dirt", type: Position::TYPE_FRONTLINE)

    choices = PeopleLocationMapReport.trainings

    assert_equal ["In-Person Training", Position::TRAINING], choices.first
    assert_equal ["Green Dot Training", "Sandman Training"], choices.drop(1).map(&:first)
  end

  test "training keeps people signed up for an active session of it in the year" do
    in_person = create_training("Training", id: Position::TRAINING)
    green_dot = create_training("Green Dot Training")
    place(@active, country: "US", state: "CA", city: "This Year", lat: 37.0, lng: -122.0)
    place(@second_active, country: "US", state: "CA", city: "Last Year", lat: 38.0, lng: -122.0)
    place(@third_active, country: "US", state: "CA", city: "Other Training", lat: 39.0, lng: -122.0)
    place(@prospective, country: "US", state: "CA", city: "Cancelled", lat: 40.0, lng: -122.0)
    place(@alpha, country: "US", state: "CA", city: "No Sign-Up", lat: 41.0, lng: -122.0)
    sign_up(@active, in_person)
    sign_up(@second_active, in_person, year: Current.year - 1)
    sign_up(@third_active, green_dot)
    sign_up(@prospective, in_person, active: false)

    training = in_person.id.to_s
    assert_equal ["This Year"], mapped_cities(training:)
    assert_equal ["Last Year"], mapped_cities(training:, training_year: (Current.year - 1).to_s)
    assert_equal ["Other Training"], mapped_cities(training: green_dot.id.to_s)
  end

  test "each signed-up person has exactly one training result" do
    in_person = create_training("Training", id: Position::TRAINING)
    place(@active, country: "US", state: "CA", city: "No Show Then Passed", lat: 36.0, lng: -122.0)
    sign_up(@active, in_person, verdict: TraineeStatus::STATUS_NO_SHOW)
    sign_up(@active, in_person, verdict: TraineeStatus::STATUS_PASSED)
    place(@second_active, country: "US", state: "CA", city: "No Row", lat: 37.0, lng: -122.0)
    sign_up(@second_active, in_person)
    place(@third_active, country: "US", state: "CA", city: "Pending Row", lat: 38.0, lng: -122.0)
    sign_up(@third_active, in_person, verdict: TraineeStatus::STATUS_PENDING)
    place(@prospective, country: "US", state: "CA", city: "No Show Then Unscored", lat: 39.0, lng: -122.0)
    sign_up(@prospective, in_person, verdict: TraineeStatus::STATUS_NO_SHOW)
    sign_up(@prospective, in_person)
    place(@alpha, country: "US", state: "CA", city: "No Show", lat: 40.0, lng: -122.0)
    sign_up(@alpha, in_person, verdict: TraineeStatus::STATUS_NO_SHOW)
    place(@inactive, country: "US", state: "CA", city: "Not Passed", lat: 41.0, lng: -122.0)
    sign_up(@inactive, in_person, verdict: TraineeStatus::STATUS_NOT_PASSED)
    # A pass from another year is not this year's result.
    sign_up(@inactive, in_person, verdict: TraineeStatus::STATUS_PASSED, year: Current.year - 1)
    place(@echelon, country: "US", state: "CA", city: "No Sign-Up", lat: 42.0, lng: -122.0)

    training = in_person.id.to_s
    assert_equal ["No Show Then Passed"], mapped_cities(training:, training_result: "completed")
    assert_equal ["No Row", "No Show Then Unscored", "Pending Row"], mapped_cities(training:, training_result: "pending")
    assert_equal ["No Show", "Not Passed"], mapped_cities(training:, training_result: "not-completed")
  end

  test "a year or result without a valid training is dropped, and unknown ones fall back" do
    inactive = create_training("Retired Training", active: false)
    [nil, "", "0", "abc", inactive.id.to_s].each do |training|
      filters = PeopleLocationMapReport.filters(training:, training_year: Current.year.to_s, training_result: "completed")
      assert_equal [nil, nil, nil], [filters.training, filters.training_year, filters.training_result], training.inspect
    end

    filters = PeopleLocationMapReport.filters(training: Position::TRAINING.to_s, training_year: "1900", training_result: "bogus")
    assert_equal [Position::TRAINING, Current.year, nil],
                 [filters.training, filters.training_year, filters.training_result]
  end

  # ---------------------------------------------------------------- clustering

  test "neighbouring cells merge at 50 miles while a person 200 miles away stays separate until within covers them" do
    # 37.44 rounds to 37.4, 37.46 rounds to 37.5 — neighbouring 0.1-degree cells (~6.9 miles apart).
    place(@active, country: "US", state: "CA", city: "Palo Alto", lat: 37.44, lng: -122.14)
    place(@second_active, country: "US", state: "CA", city: "Palo Alto", lat: 37.46, lng: -122.14)
    # ~200 miles south along the same longitude (~2.9 degrees south).
    place(@third_active, country: "US", state: "CA", city: "Bakersfield", lat: 34.54, lng: -122.14)

    at_50 = PeopleLocationMapReport.execute(PeopleLocationMapReport.filters(country: "US", within: 50))

    assert_equal 2, at_50.areas.size
    assert_equal [["Palo Alto, CA", 2], ["Bakersfield, CA", 1]],
                 at_50.areas.map { |area| [area.label, area.count] }

    wider = PeopleLocationMapReport.filters(country: "US").with(within: 250)
    at_250 = PeopleLocationMapReport.execute(wider)

    assert_equal 1, at_250.areas.size
    assert_equal 3, at_250.areas.first.count
  end

  test "cells about 20 miles apart stay separate at within 10 miles" do
    # 37.4 and 37.7 at the same longitude are ~20.7 miles apart.
    place(@active, country: "US", state: "CA", city: "San Jose", lat: 37.41, lng: -122.01)
    place(@second_active, country: "US", state: "CA", city: "San Francisco", lat: 37.71, lng: -122.01)

    at_10 = PeopleLocationMapReport.execute(PeopleLocationMapReport.filters(country: "US", within: 10))

    assert_equal 2, at_10.areas.size
    assert_equal ["San Francisco, CA", "San Jose, CA"], at_10.areas.map(&:label)

    at_25 = PeopleLocationMapReport.execute(PeopleLocationMapReport.filters(country: "US", within: 25))
    assert_equal 1, at_25.areas.size
    assert_equal 2, at_25.areas.first.count
  end

  test "an area position is its larger seed cell centre with one decimal, never an average" do
    # Larger cell (2 people): rounds to (37.8, -122.4).
    place(@active, country: "US", state: "CA", city: "San Francisco", lat: 37.7749, lng: -122.4194)
    place(@second_active, country: "US", state: "CA", city: "San Francisco", lat: 37.7811, lng: -122.4312)
    # Smaller neighbouring cell (1 person): rounds to (37.9, -122.3), ~9 miles away.
    place(@third_active, country: "US", state: "CA", city: "Berkeley", lat: 37.8715, lng: -122.2730)

    result = PeopleLocationMapReport.execute(PeopleLocationMapReport.filters(country: "US", within: 50))

    assert_equal 1, result.areas.size
    area = result.areas.first
    assert_equal 3, area.count
    assert_equal 37.8, area.latitude
    assert_equal(-122.4, area.longitude)
  end

  test "equal-sized cells and equal-count labels break ties deterministically" do
    # Two equal-sized cells (1 person each) within 50 miles:
    # cell (37.4, -122.4) has smaller latitude than (37.8, -122.4), so it is the seed.
    place(@active, country: "US", state: "CA", city: "Oakland", lat: 37.8044, lng: -122.4101)
    place(@second_active, country: "US", state: "CA", city: "Berkeley", lat: 37.4044, lng: -122.4101)

    first_run = PeopleLocationMapReport.execute(PeopleLocationMapReport.filters(country: "US", within: 50))
    second_run = PeopleLocationMapReport.execute(PeopleLocationMapReport.filters(country: "US", within: 50))

    assert_equal first_run, second_run
    area = first_run.areas.first
    assert_equal 37.4, area.latitude
    assert_equal(-122.4, area.longitude)
    assert_equal "Berkeley, CA", area.label
  end

  # ---------------------------------------------------------------- labels

  test "case and whitespace variants of one city count together and show the most common spelling" do
    place(@active, country: "US", state: "CA", city: "San Francisco", lat: 37.77, lng: -122.42)
    place(@second_active, country: "US", state: "CA", city: "  san francisco ", lat: 37.77, lng: -122.42)
    place(@third_active, country: "US", state: "CA", city: "San Francisco", lat: 37.78, lng: -122.42)
    place(@prospective, country: "US", state: "CA", city: "Oakland", lat: 37.80, lng: -122.27)
    place(@alpha, country: "US", state: "CA", city: "Oakland", lat: 37.80, lng: -122.27)

    result = PeopleLocationMapReport.execute(PeopleLocationMapReport.filters(country: "US", within: 50))

    assert_equal ["San Francisco, CA"], result.areas.map(&:label)
    assert_equal [5], result.areas.map(&:count)
  end

  test "blank city falls back to state, blank city and state fall back to country then Place not on file" do
    # Written directly to the columns: new saves require city/country, and this
    # exercises existing rows on file with missing address fields.
    @active.update_columns(country: "US", state: "CA", city: "",
                           latitude: 37.77, longitude: -122.42,
                           geocoding_status: Person::GEOCODING_SUCCESS)
    @second_active.update_columns(country: "US", state: "", city: "",
                                  latitude: 40.71, longitude: -74.01,
                                  geocoding_status: Person::GEOCODING_SUCCESS)
    @third_active.update_columns(country: "", state: "", city: "",
                                 latitude: 25.00, longitude: -80.00,
                                 geocoding_status: Person::GEOCODING_SUCCESS)

    without_country = PeopleLocationMapReport.execute(PeopleLocationMapReport.filters)
    assert_equal ["CA, United States", "Place not on file", "United States"],
                 without_country.areas.map(&:label)

    with_country = PeopleLocationMapReport.execute(PeopleLocationMapReport.filters(country: "US"))
    assert_equal ["CA", "United States"], with_country.areas.map(&:label)
  end

  test "country label is appended only when no country filter is set" do
    place(@active, country: "GB", state: "", city: "London", lat: 51.51, lng: -0.13)
    place(@second_active, country: "US", state: "CA", city: "San Francisco", lat: 37.77, lng: -122.42)

    all_countries = PeopleLocationMapReport.execute(PeopleLocationMapReport.filters)
    assert_equal ["London, United Kingdom", "San Francisco, CA, United States"],
                 all_countries.areas.map(&:label)

    gb_only = PeopleLocationMapReport.execute(PeopleLocationMapReport.filters(country: "GB"))
    assert_equal ["London"], gb_only.areas.map(&:label)

    us_only = PeopleLocationMapReport.execute(PeopleLocationMapReport.filters(country: "US"))
    assert_equal ["San Francisco, CA"], us_only.areas.map(&:label)
  end

  # ---------------------------------------------------------------- counts & order

  test "mapped and unmapped counts exclude people without coordinates from areas" do
    place(@active, country: "GB", state: "", city: "London", lat: 51.51, lng: -0.13)
    place(@second_active, country: "GB", state: "", city: "Manchester", lat: nil, lng: nil)
    place(@retired, country: "GB", state: "", city: "Bristol", lat: nil, lng: nil)

    result = PeopleLocationMapReport.execute(PeopleLocationMapReport.filters(country: "GB"))

    assert_equal 1, result.mapped
    assert_equal 2, result.unmapped
    assert_equal [PeopleLocationMapReport::Area.new(label: "London", person_ids: [@active.id], latitude: 51.5, longitude: -0.1)],
                 result.areas
  end

  test "areas are ordered by count descending then label ascending" do
    # Two people in Reno, one in Austin, one in Seattle.
    place(@active, country: "US", state: "NV", city: "Reno", lat: 39.53, lng: -119.81)
    place(@second_active, country: "US", state: "NV", city: "Reno", lat: 39.52, lng: -119.82)
    place(@third_active, country: "US", state: "WA", city: "Seattle", lat: 47.61, lng: -122.33)
    place(@prospective, country: "US", state: "TX", city: "Austin", lat: 30.27, lng: -97.74)

    result = PeopleLocationMapReport.execute(PeopleLocationMapReport.filters(country: "US"))

    assert_equal [["Reno, NV", 2], ["Austin, TX", 1], ["Seattle, WA", 1]],
                 result.areas.map { |area| [area.label, area.count] }
  end
end
