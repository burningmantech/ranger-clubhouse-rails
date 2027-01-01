# frozen_string_literal: true

require "test_helper"

class PersonTeamTest < ActiveSupport::TestCase
  include TimesheetAdminTestHelper # ensure_role

  # The roles a membership grants are the team's, so ending the membership
  # leaves them: a has_many through a column team_role never had made this
  # raise CompositePrimaryKeyMismatchError instead.
  test "destroying a membership leaves the team's roles alone" do
    team = teams(:council_cadre)
    membership = PersonTeam.create!(person: person(:ranger_with_custom_gender), team:)
    ensure_role(Role::MENTOR_INTERFACE, "Mentor")
    TeamRole.create!(team:, role_id: Role::MENTOR_INTERFACE)

    assert_difference -> { PersonTeam.count }, -1 do
      assert_no_difference -> { TeamRole.where(team:).count } do
        membership.destroy!
      end
    end
  end

  # TR-MODELS-07: every caller checks membership before adding, so the row that
  # is already there stands for a racing request that inserted it after the check.
  test "add_person answers a member added by a racing request as already done" do
    team = teams(:khaki_team)
    person_id = person(:active_ranger).id
    PersonTeam.find_or_create_by!(team_id: team.id, person_id:)

    assert_no_difference -> { PersonTeamLog.count } do
      assert_nil PersonTeam.add_person(team.id, person_id)
    end
  end
end
