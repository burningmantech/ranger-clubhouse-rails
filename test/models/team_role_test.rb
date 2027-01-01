# frozen_string_literal: true

require "test_helper"

class TeamRoleTest < ActiveSupport::TestCase
  setup do
    @person = person(:active_ranger)
    @team = teams(:mentor_cadre)
    @role = Role.find_or_create_by!(id: Role::TRAINING_INTERFACE) { |r| r.title = "Trainer" }

    TeamRole.find_or_create_by!(team_id: @team.id, role_id: @role.id)
  end

  # TR-MODELS-07: the grant exists already (setup), as it would when another
  # request inserted it after this one's exists? check.
  test "add answers a role granted by a racing request as already done" do
    TeamRole.define_singleton_method(:exists?) { |*| false }
    begin
      assert_no_difference -> { ActionLog.where(event: "team-role-add").count } do
        assert_nil TeamRole.add(@team.id, @role.id)
      end
    ensure
      TeamRole.singleton_class.remove_method(:exists?)
    end

    assert_equal 1, TeamRole.where(team_id: @team.id, role_id: @role.id).count
  end

  test "PositionRole.add answers a role granted by a racing request as already done" do
    position = positions(:ood_position)
    PositionRole.find_or_create_by!(position_id: position.id, role_id: @role.id)
    PositionRole.define_singleton_method(:exists?) { |*| false }
    begin
      assert_no_difference -> { ActionLog.where(event: "position-role-add").count } do
        assert_nil PositionRole.add(position.id, @role.id)
      end
    ensure
      PositionRole.singleton_class.remove_method(:exists?)
    end

    assert_equal 1, PositionRole.where(position_id: position.id, role_id: @role.id).count
  end
end
