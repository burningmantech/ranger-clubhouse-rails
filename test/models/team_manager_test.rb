# frozen_string_literal: true

require "test_helper"

class TeamManagerTest < ActiveSupport::TestCase
  # TR-MODELS-07: a second request that passed the exists? check after the first
  # inserted the row hits the unique index, and is answered as "already a manager".
  test "add_person answers a manager added by a racing request as already done" do
    team = teams(:khaki_team)
    person_id = person(:active_ranger).id
    TeamManager.find_or_create_by!(team_id: team.id, person_id:)

    TeamManager.define_singleton_method(:exists?) { |*| false }
    begin
      assert_no_difference -> { ActionLog.where(event: "team-manager-add").count } do
        assert_nil TeamManager.add_person(team.id, person_id)
      end
    ensure
      TeamManager.singleton_class.remove_method(:exists?)
    end

    assert_equal 1, TeamManager.where(team_id: team.id, person_id:).count
  end
end
