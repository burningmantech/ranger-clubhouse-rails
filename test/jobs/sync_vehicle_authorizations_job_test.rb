# frozen_string_literal: true

require "test_helper"

class SyncVehicleAuthorizationsJobTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers

  setup do
    travel_to Time.zone.local(2026, 1, 1, 0, 5, 0)
    PersonAuthorization.delete_all
    PersonTeam.delete_all
    PersonPosition.delete_all
    PersonSlot.delete_all
    Team.update_all(active: true, mvr_eligible: false, pvr_eligible: false)
    Position.update_all(active: true, mvr_eligible: false, pvr_eligible: false, mvr_signup_eligible: false)
  end

  teardown { travel_back }

  test "perform syncs current-year thru-* authorizations with no actor" do
    ranger = person(:active_ranger)
    team = teams(:council_cadre)
    team.update_columns(active: true, mvr_eligible: true)
    PersonTeam.create!(person: ranger, team:)

    SyncVehicleAuthorizationsJob.perform_now

    row = PersonAuthorization.find_by(
      person_id: ranger.id,
      year: Current.year,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::THRU_TEAM,
      entity_id: team.id
    )
    assert_not_nil row
    assert_nil row.authorized_by_id
    assert_equal Time.current, row.authorized_at
  end
end
