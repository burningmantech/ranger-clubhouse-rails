# frozen_string_literal: true

require "test_helper"

# Guards the two validation-ordering rules the registry depends on. Both were
# broken until the registry port exercised them: nothing else in the app ever
# created a fleet vehicle, or a personal vehicle from a callsign, through the
# ActiveRecord layer.
class VehicleTest < ActiveSupport::TestCase
  include AuthorizationTestHelper
  include PersonTestFactory

  test "a fleet vehicle saves without an owner" do
    vehicle = Vehicle.new(type: Vehicle::FLEET,
                          event_year: 2026,
                          team_assignment: "Logistics",
                          vehicle_make: "GMC",
                          vehicle_model: "Sierra",
                          vehicle_color: "Green")

    assert vehicle.save, vehicle.errors.full_messages.join(", ")
    assert_nil vehicle.person_id
  end

  test "a personal vehicle resolves its owner from the callsign alone" do
    person = person(:active_ranger)

    vehicle = Vehicle.new(type: Vehicle::PERSONAL,
                          callsign: person.callsign,
                          event_year: 2026,
                          vehicle_make: "Subaru",
                          vehicle_model: "Outback",
                          vehicle_color: "Blue")

    assert vehicle.save, vehicle.errors.full_messages.join(", ")
    assert_equal person.id, vehicle.person_id
  end

  test "an unknown callsign is rejected rather than silently dropped" do
    vehicle = Vehicle.new(type: Vehicle::PERSONAL,
                          callsign: "NoSuchCallsignAnywhere",
                          event_year: 2026,
                          vehicle_make: "Ford",
                          vehicle_model: "F-350",
                          vehicle_color: "White")

    assert_not vehicle.save
    assert_includes vehicle.errors[:callsign], "Callsign not found."
  end

  test "a personal vehicle with neither callsign nor owner reports the missing callsign" do
    vehicle = Vehicle.new(type: Vehicle::PERSONAL,
                          event_year: 2026,
                          vehicle_make: "Ford",
                          vehicle_model: "F-350",
                          vehicle_color: "White")

    assert_not vehicle.save
    assert_includes vehicle.errors[:callsign], "Missing callsign."
  end

  test "a record with no type at all still reports the missing callsign, not a bare person_id error" do
    # normalize_fields defaults type to PERSONAL, and must run before the
    # callsign check so the error names the field the form actually shows.
    vehicle = Vehicle.new(event_year: 2026,
                          vehicle_make: "Ford",
                          vehicle_model: "F-350",
                          vehicle_color: "White")

    assert_not vehicle.save
    assert_includes vehicle.errors[:callsign], "Missing callsign."
  end

  test "fleet vehicles are force-approved on save" do
    vehicle = Vehicle.create!(type: Vehicle::FLEET,
                              status: Vehicle::PENDING,
                              event_year: 2026,
                              team_assignment: "Logistics",
                              vehicle_make: "GMC",
                              vehicle_model: "Sierra",
                              vehicle_color: "Green")

    assert_equal Vehicle::APPROVED, vehicle.status
  end

  # A request whose owner account is gone (vehicle.person_id is set NULL by its
  # foreign key) has no callsign, and the list is ordered by callsign. Left in,
  # it stopped the reviewers' nightly mail from being built at all.
  test "find_all_pending skips a request whose owner is gone" do
    kept = vehicle(:pending_vehicle)
    # The list is the current year's: read it in the year the fixture is filed under.
    travel_to Time.zone.local(kept.event_year, 7, 1, 12)
    Current.reset
    owner = create_person("Ghost")
    orphan = Vehicle.create!(person: owner, type: Vehicle::PERSONAL,
                             status: Vehicle::PENDING, event_year: kept.event_year,
                             license_number: "GHOST01", vehicle_make: "Ford",
                             vehicle_model: "Ranger", vehicle_color: "Grey")
    owner.destroy!

    assert_nil orphan.reload.person_id
    pending = Vehicle.find_all_pending

    assert_includes pending.map(&:id), kept.id
    assert_not_includes pending.map(&:id), orphan.id
  end

  test "find_for_query and retrieve_all_for_person_year report boolean motorpool signature for the vehicle year" do
    owner = create_person("Driver")
    other = create_person("UnsignedDriver")
    signed_vehicle = Vehicle.create!(person: owner, type: Vehicle::PERSONAL, status: Vehicle::APPROVED,
                                     event_year: 2026, license_number: "SIGN26",
                                     vehicle_make: "Ford", vehicle_model: "Ranger", vehicle_color: "Red")
    unsigned_vehicle = Vehicle.create!(person: other, type: Vehicle::PERSONAL, status: Vehicle::APPROVED,
                                       event_year: 2026, license_number: "UNSG26",
                                       vehicle_make: "Ford", vehicle_model: "Ranger", vehicle_color: "Blue")

    # Signature in 2025 must not count for 2026.
    PersonAgreement.create!(person: other, agreement_tag: Document::MOTORPOOL_POLICY_TAG, year: 2025)
    PersonAgreement.create!(person: owner, agreement_tag: Document::MOTORPOOL_POLICY_TAG, year: 2026)

    found = Vehicle.find_for_query(event_year: 2026).index_by(&:id)
    assert_equal true, found[signed_vehicle.id].signed_motorpool_agreement
    assert_equal false, found[unsigned_vehicle.id].signed_motorpool_agreement

    assert_equal true, Vehicle.retrieve_all_for_person_year(owner.id, 2026).sole.signed_motorpool_agreement
    assert_equal false, Vehicle.retrieve_all_for_person_year(other.id, 2026).sole.signed_motorpool_agreement

    signed_vehicle.load_relationships
    unsigned_vehicle.load_relationships
    assert_equal true, signed_vehicle.signed_motorpool_agreement
    assert_equal false, unsigned_vehicle.signed_motorpool_agreement
  end

  test "find_for_query matches % and _ in a plate or sticker as themselves" do
    assert_not_empty Vehicle.find_for_query(license_number: "RANGER")
    %i[license_number sticker_number number].each do |field|
      assert_empty Vehicle.find_for_query(field => "%"), "#{field}: % must not match every vehicle"
      assert_empty Vehicle.find_for_query(field => "_"), "#{field}: _ must not match every vehicle"
    end
  end

  test "a person with both a manual and an automatic insurance row has each vehicle listed once" do
    owner = create_person("DoubleInsured")
    other = create_person("Uninsured")
    insured_vehicle = Vehicle.create!(person: owner, type: Vehicle::PERSONAL, status: Vehicle::APPROVED,
                                      event_year: 2026, license_number: "INS26",
                                      vehicle_make: "Ford", vehicle_model: "Ranger", vehicle_color: "White")
    uninsured_vehicle = Vehicle.create!(person: other, type: Vehicle::PERSONAL, status: Vehicle::APPROVED,
                                        event_year: 2026, license_number: "NOINS26",
                                        vehicle_make: "Ford", vehicle_model: "Ranger", vehicle_color: "Black")

    record_authorization(owner, PersonAuthorization::ORG_VEHICLE_INSURANCE, year: 2026,
                         thru: PersonAuthorization::MANUAL)
    record_authorization(owner, PersonAuthorization::ORG_VEHICLE_INSURANCE, year: 2026,
                         thru: PersonAuthorization::AUTOMATIC)
    # Prior-year insurance must not count for 2026.
    record_authorization(other, PersonAuthorization::ORG_VEHICLE_INSURANCE, year: 2025,
                         thru: PersonAuthorization::MANUAL)

    found = Vehicle.find_for_query(person_id: owner.id, event_year: 2026)
    assert_equal [insured_vehicle.id], found.map(&:id)
    assert_equal true, found.sole.org_vehicle_insurance

    per_person = Vehicle.retrieve_all_for_person_year(owner.id, 2026)
    assert_equal [insured_vehicle.id], per_person.map(&:id)
    assert_equal true, per_person.sole.org_vehicle_insurance

    other_found = Vehicle.find_for_query(person_id: other.id, event_year: 2026)
    assert_equal false, other_found.sole.org_vehicle_insurance
    assert_equal false, Vehicle.retrieve_all_for_person_year(other.id, 2026).sole.org_vehicle_insurance

    insured_vehicle.load_relationships
    uninsured_vehicle.load_relationships
    assert_equal true, insured_vehicle.org_vehicle_insurance
    assert_equal false, uninsured_vehicle.org_vehicle_insurance
  end
end
