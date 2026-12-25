# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261226000002_drop_vehicle_authorization_flags.rb")

# The columns are gone already, so only the late conversion before the drop is run.
class DropVehicleAuthorizationFlagsTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers
  include VehicleFlagTestHelper

  FLAGGED_AT = Time.zone.local(2026, 12, 24, 18, 0, 0)

  setup do
    travel_to Time.zone.local(2026, 12, 24, 19, 0, 0)
    Current.reset

    PersonAuthorization.delete_all
    PersonEvent.delete_all
    ActionLog.delete_all
    add_vehicle_flags

    @ranger = person(:active_ranger)
    @other = person(:echelon_ranger)
    @admin = person(:inactive_ranger)
    @team = teams(:council_cadre)
  end

  teardown do
    remove_vehicle_flags
    Current.reset
    travel_back
  end

  test "late flag with log gets who and when, without log gets nil, and existing manual row is left alone" do
    existing_at = Time.zone.local(2026, 5, 1, 9, 0, 0)
    existing = PersonAuthorization.create!(
      person: @ranger,
      year: 2026,
      authorization_type: PersonAuthorization::PERSONAL_VEHICLE,
      authorized_thru: PersonAuthorization::MANUAL,
      authorized_at: existing_at,
      authorized_by_id: @other.id
    )

    flag_event(@ranger, 2026,
               may_request_stickers: true,
               org_vehicle_insurance: true,
               mvr_eligible: true)
    log_row("person-event-update", person_id: @admin.id, target_person_id: @ranger.id, created_at: FLAGGED_AT,
            data: { org_vehicle_insurance: [false, true], "person_id:year" => { person_id: @ranger.id, year: 2026 } })

    output = convert

    kept = PersonAuthorization.find_by!(person: @ranger, year: 2026,
                                        authorization_type: PersonAuthorization::PERSONAL_VEHICLE,
                                        authorized_thru: PersonAuthorization::MANUAL)
    assert_equal [existing.id, existing_at, @other.id], [kept.id, kept.authorized_at, kept.authorized_by_id]

    with_log = PersonAuthorization.find_by!(person: @ranger, year: 2026,
                                            authorization_type: PersonAuthorization::ORG_VEHICLE_INSURANCE,
                                            authorized_thru: PersonAuthorization::MANUAL)
    assert_equal [FLAGGED_AT, @admin.id], [with_log.authorized_at, with_log.authorized_by_id]

    without_log = PersonAuthorization.find_by!(person: @ranger, year: 2026,
                                               authorization_type: PersonAuthorization::MVR_ELIGIBLE,
                                               authorized_thru: PersonAuthorization::MANUAL)
    assert_nil without_log.authorized_at
    assert_nil without_log.authorized_by_id

    assert_includes output, "personal-vehicle: 0 late rows added, 0 revoked since, 0 manual rows with flag turned off since"
    assert_includes output, "org-vehicle-insurance: 1 late rows added, 0 revoked since, 0 manual rows with flag turned off since"
    assert_includes output, "mvr-eligible: 1 late rows added, 0 revoked since, 0 manual rows with flag turned off since"
  end

  test "a flag whose authorization was revoked through VehicleEligibility.revoke does not come back" do
    Current.person = @admin
    flag_event(@ranger, 2026, org_vehicle_insurance: true)
    PersonAuthorization.create!(
      person: @ranger,
      year: 2026,
      authorization_type: PersonAuthorization::ORG_VEHICLE_INSURANCE,
      authorized_thru: PersonAuthorization::MANUAL
    )
    VehicleEligibility.revoke(person_id: @ranger.id, year: 2026, type: PersonAuthorization::ORG_VEHICLE_INSURANCE)

    output = convert

    assert_nil PersonAuthorization.find_by(person: @ranger, year: 2026,
                                           authorization_type: PersonAuthorization::ORG_VEHICLE_INSURANCE,
                                           authorized_thru: PersonAuthorization::MANUAL)
    assert_includes output, "org-vehicle-insurance: 0 late rows added, 1 revoked since, 0 manual rows with flag turned off since"
  end

  test "a person holding the type through a team still gets the manual row for a late flag" do
    PersonAuthorization.create!(
      person: @ranger,
      year: 2026,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::THRU_TEAM,
      entity_id: @team.id
    )
    flag_event(@ranger, 2026, mvr_eligible: true)

    output = convert

    assert PersonAuthorization.exists?(person: @ranger, year: 2026,
                                       authorization_type: PersonAuthorization::MVR_ELIGIBLE,
                                       authorized_thru: PersonAuthorization::MANUAL,
                                       entity_id: PersonAuthorization::NO_ENTITY)
    assert PersonAuthorization.exists?(person: @ranger, year: 2026,
                                       authorization_type: PersonAuthorization::MVR_ELIGIBLE,
                                       authorized_thru: PersonAuthorization::THRU_TEAM,
                                       entity_id: @team.id)
    assert_includes output, "mvr-eligible: 1 late rows added, 0 revoked since, 0 manual rows with flag turned off since"
  end

  test "a manual row with flag off is reported when unlogged, not reported when made through authorize, and never deleted" do
    Current.person = @admin
    # Converted row whose flag was later turned off (no person-authorization-create log).
    converted = PersonAuthorization.insert_all!([
      {
        person_id: @ranger.id,
        year: 2026,
        authorization_type: PersonAuthorization::MVR_ELIGIBLE,
        authorized_thru: PersonAuthorization::MANUAL,
        entity_id: PersonAuthorization::NO_ENTITY
      }
    ])
    assert_equal 1, converted.length

    # New-page row created through VehicleEligibility.authorize (has create log, never had a flag).
    new_row = VehicleEligibility.authorize(
      person_id: @other.id,
      year: 2026,
      type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_by_id: @admin.id
    )

    output = convert

    assert PersonAuthorization.exists?(person: @ranger, year: 2026,
                                       authorization_type: PersonAuthorization::MVR_ELIGIBLE,
                                       authorized_thru: PersonAuthorization::MANUAL)
    assert PersonAuthorization.exists?(id: new_row.id)
    assert_includes output,
                    "mvr-eligible: 0 late rows added, 0 revoked since, " \
                    "1 manual rows with flag turned off since (#{@ranger.id}/2026)"
    assert_not_includes output, "#{@other.id}/2026"
  end

  test "running the late conversion a second time adds nothing" do
    flag_event(@ranger, 2026, mvr_eligible: true)

    convert
    snapshot = PersonAuthorization.order(:id).pluck(
      :id, :person_id, :year, :authorization_type, :authorized_thru, :entity_id, :authorized_at, :authorized_by_id
    )

    output = convert

    assert_equal snapshot, PersonAuthorization.order(:id).pluck(
      :id, :person_id, :year, :authorization_type, :authorized_thru, :entity_id, :authorized_at, :authorized_by_id
    )
    assert_includes output, "mvr-eligible: 0 late rows added, 0 revoked since, 0 manual rows with flag turned off since"
  end

  private

  def convert = capture_io { DropVehicleAuthorizationFlags.new.send(:convert_late_flags) }.first
end
