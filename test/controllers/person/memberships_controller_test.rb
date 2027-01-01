# frozen_string_literal: true

require "test_helper"

# rubocop:disable Style/ClassAndModuleChildren

class Person::MembershipsControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TimesheetAdminTestHelper

  setup do
    Rails.cache.clear

    @target = person(:active_ranger)
    @admin = person(:auditor_ranger)
    @manager = person(:echelon_ranger)

    ensure_role(Role::ADMIN, "Admin")
    ensure_role(Role::TRAINING_INTERFACE, "Trainer")
    ensure_role(Role::TECH_NINJA, "Tech Ninja")
    ensure_role(Role::EVENT_MANAGEMENT, "Event Management")

    grant_role(@admin, Role::ADMIN)
    grant_role(@manager, Role::TRAINING_INTERFACE)
    grant_role(@manager, Role::EVENT_MANAGEMENT)

    TeamManager.find_or_create_by!(person_id: @manager.id, team_id: teams(:mentor_cadre).id)
    TeamManager.find_or_create_by!(person_id: @manager.id, team_id: teams(:green_dot_cadre).id)

    @general_position = build_position("General Support", new_user_eligible: true)
    @mentor_public = build_position("Mentor Public Access",
                                    team: teams(:mentor_cadre),
                                    new_user_eligible: true,
                                    team_category: Position::TEAM_CATEGORY_PUBLIC)
    @mentor_shared = build_position("Mentor Shared Duty",
                                    team: teams(:mentor_cadre),
                                    deselect_on_team_join: true,
                                    team_category: Position::TEAM_CATEGORY_ALL_MEMBERS)
    @green_dot_optional = build_position("Green Dot Guide",
                                         team: teams(:green_dot_cadre),
                                         team_category: Position::TEAM_CATEGORY_OPTIONAL)
  end

  teardown do
    Rails.cache.clear
  end

  test "admin edit shows general positions and current memberships" do
    sign_in_as(@admin)
    @general_position.roles << Role.find(Role::ADMIN)

    get edit_person_membership_path(@target)

    assert_response :success
    assert_select "h1, h2", text: /Manage Teams & Positions .* TestRanger/i
    assert_select "h2", text: /General Positions/i, count: 1
    assert_select "span", text: /General Support/
    assert_select "span", text: /All Accounts/
    assert_select "article#team-box-#{teams(:council_cadre).id}", text: /Council Cadre/
    assert_select "article#team-box-#{teams(:khaki_team).id}", text: /Khaki Delegation/
    # The permission list is a native <details> dropdown named for assistive tech.
    assert_select "details.dropdown > summary", text: /1 Permission/
    assert_select "ul[aria-label='Granted Permissions'] li", text: "Admin"
    council = teams(:council_cadre).id
    assert_select "label[for=team-#{council}] > input#team-#{council}[name=?][value=?]",
                  "person_membership_form[team_ids][]", council.to_s
    assert_select "label[for=team-manager-#{council}]", text: "Is Team Manager"
    assert_select "input[type=hidden][name=?]", "person_membership_form[team_ids][]", count: 1
  end

  test "non-admin edit only shows manageable teams" do
    sign_in_as(@manager)

    get edit_person_membership_path(@target)

    assert_response :success
    assert_select "h2", text: /General Positions/i, count: 0
    assert_select "article#team-box-#{teams(:mentor_cadre).id}", text: /Mentor Cadre/
    assert_select "article#team-box-#{teams(:green_dot_cadre).id}", text: /Green Dot Cadre/
    assert_select "article#team-box-#{teams(:council_cadre).id}", count: 0
    assert_select "article#team-box-#{teams(:khaki_team).id}", count: 0
  end

  # Roster Management's rule: a Tech Ninja manages every team, Admin or not.
  # Event Management is what opens a person's pages to them at all.
  test "a Tech Ninja who is not an Admin sees and saves every team and position" do
    ninja = person(:retired_ranger)
    PersonRole.where(person_id: ninja.id, role_id: Role::ADMIN).delete_all
    TeamManager.where(person_id: ninja.id).delete_all
    grant_role(ninja, Role::TECH_NINJA)
    grant_role(ninja, Role::EVENT_MANAGEMENT)
    sign_in_as(ninja)
    assert_not ninja.has_role?(Role::ADMIN), "the Tech Ninja must not hold Admin for this test"

    get edit_person_membership_path(@target)

    assert_response :success
    assert_select "h2", text: /General Positions/i, count: 1
    assert_select "article#team-box-#{teams(:council_cadre).id}", text: /Council Cadre/
    assert_select "article#team-box-#{teams(:mentor_cadre).id}", text: /Mentor Cadre/
    assert_no_match "You do not currently manage any teams or positions", response.body

    patch person_membership_path(@target), params: {
      person_membership_form: { team_ids: ["", *PersonTeam.where(person_id: @target.id).pluck(:team_id), teams(:green_dot_cadre).id],
                                manager_ids: [""],
                                position_ids: ["", *PersonPosition.where(person_id: @target.id).pluck(:position_id), @general_position.id] }
    }

    assert_redirected_to person_path(@target)
    assert PersonTeam.have_team(teams(:green_dot_cadre).id, @target.id)
    assert PersonPosition.have_position?(@target.id, @general_position.id)
  end

  test "update only changes memberships and positions the user can manage" do
    sign_in_as(@manager)

    patch person_membership_path(@target), params: {
      person_membership_form: {
        team_ids: [teams(:mentor_cadre).id, teams(:green_dot_cadre).id],
        manager_ids: [teams(:green_dot_cadre).id],
        position_ids: [
          positions(:mentor_manager).id,
          @green_dot_optional.id,
          @general_position.id
        ]
      }
    }

    assert_redirected_to person_path(@target)
    assert PersonTeam.have_team(teams(:green_dot_cadre).id, @target.id)
    assert TeamManager.exists?(team_id: teams(:green_dot_cadre).id, person_id: @target.id)
    assert PersonPosition.have_position?(@target.id, @green_dot_optional.id)
    assert_not PersonPosition.have_position?(@target.id, @general_position.id)

    assert PersonTeam.have_team(teams(:council_cadre).id, @target.id)
    assert PersonTeam.have_team(teams(:khaki_team).id, @target.id)
    assert PersonPosition.have_position?(@target.id, positions(:council_manager).id)
    assert PersonPosition.have_position?(@target.id, positions(:khaki_supervisor).id)
  end

  # What the form sends with every box unchecked: each list's hidden blank.
  EVERYTHING_UNCHECKED = { person_membership_form: { team_ids: [""], manager_ids: [""], position_ids: [""] } }.freeze

  test "unchecking a person's last team and last position removes them" do
    sign_in_as(@admin)
    PersonTeam.where(person_id: @target.id).where.not(team_id: teams(:mentor_cadre).id).delete_all
    PersonPosition.where(person_id: @target.id).where.not(position_id: positions(:mentor_manager).id).delete_all

    patch person_membership_path(@target), params: EVERYTHING_UNCHECKED

    assert_redirected_to person_path(@target)
    assert_not PersonTeam.have_team(teams(:mentor_cadre).id, @target.id)
    assert_not PersonPosition.have_position?(@target.id, positions(:mentor_manager).id)
  end

  test "a team manager unchecking every box removes only what they manage" do
    sign_in_as(@manager)

    patch person_membership_path(@target), params: EVERYTHING_UNCHECKED

    assert_redirected_to person_path(@target)
    assert_not PersonTeam.have_team(teams(:mentor_cadre).id, @target.id)
    assert_not PersonPosition.have_position?(@target.id, positions(:mentor_manager).id)
    assert PersonTeam.have_team(teams(:council_cadre).id, @target.id)
    assert PersonPosition.have_position?(@target.id, positions(:council_manager).id)
  end

  test "a list the request leaves out is left alone" do
    sign_in_as(@admin)
    TeamManager.find_or_create_by!(person_id: @target.id, team_id: teams(:mentor_cadre).id)
    team_ids = PersonTeam.where(person_id: @target.id).pluck(:team_id).map(&:to_s)
    position_ids = PersonPosition.where(person_id: @target.id).pluck(:position_id).sort

    patch person_membership_path(@target), params: { person_membership_form: { team_ids: ["", *team_ids] } }

    assert_redirected_to person_path(@target)
    assert TeamManager.exists?(team_id: teams(:mentor_cadre).id, person_id: @target.id)
    assert_equal position_ids, PersonPosition.where(person_id: @target.id).pluck(:position_id).sort
  end

  test "a scope that is not a set of lists is refused rather than clearing anything" do
    sign_in_as(@admin)
    TeamManager.find_or_create_by!(person_id: @target.id, team_id: teams(:mentor_cadre).id)

    [{}, { person_membership_form: "x" }].each do |params|
      patch person_membership_path(@target), params: params

      assert_response :bad_request, params.inspect
    end
    assert TeamManager.exists?(team_id: teams(:mentor_cadre).id, person_id: @target.id)
  end

  # Dropped, the junk would read as "fewer ids" and clear what it stood in for.
  test "a list holding something that is not an id is refused rather than clearing anything" do
    sign_in_as(@manager)

    patch person_membership_path(@target),
          params: { person_membership_form: { team_ids: ["", "abc"], manager_ids: [""], position_ids: [""] } }

    assert_response :bad_request
    assert PersonTeam.have_team(teams(:mentor_cadre).id, @target.id)
    assert PersonPosition.have_position?(@target.id, positions(:mentor_manager).id)
  end

  test "a team manager without Event Management is refused the page and the save" do
    PersonRole.where(person_id: @manager.id, role_id: Role::EVENT_MANAGEMENT).delete_all
    RoleManager.purge_person(@manager.id.to_s)
    sign_in_as(@manager)

    get edit_person_membership_path(@target)

    assert_redirected_to person_path(@target)

    patch person_membership_path(@target), params: EVERYTHING_UNCHECKED

    assert_redirected_to person_path(@target)
    assert PersonTeam.have_team(teams(:mentor_cadre).id, @target.id)
    assert PersonPosition.have_position?(@target.id, positions(:mentor_manager).id)
  end

  test "a removal that would take away a guarded role the actor lacks is refused, an Admin's included" do
    TeamRole.create!(team_id: teams(:mentor_cadre).id, role_id: Role::TECH_NINJA)
    PositionRole.create!(position_id: positions(:mentor_manager).id, role_id: Role::ADMIN)

    # A team manager with Event Management holds neither role.
    sign_in_as(@manager)
    patch person_membership_path(@target),
          params: { person_membership_form: { position_ids: ["", *(PersonPosition.where(person_id: @target.id).pluck(:position_id) - [positions(:mentor_manager).id])] } }

    assert_response :unprocessable_entity
    assert PersonPosition.have_position?(@target.id, positions(:mentor_manager).id)

    # An Admin holds Admin but not Tech Ninja.
    sign_in_as(@admin)
    patch person_membership_path(@target),
          params: { person_membership_form: { team_ids: ["", *(PersonTeam.where(person_id: @target.id).pluck(:team_id) - [teams(:mentor_cadre).id])] } }

    assert_response :unprocessable_entity
    assert PersonTeam.have_team(teams(:mentor_cadre).id, @target.id)

    # Holding the role lets the same removal through.
    grant_role(@admin, Role::TECH_NINJA)
    patch person_membership_path(@target),
          params: { person_membership_form: { team_ids: ["", *(PersonTeam.where(person_id: @target.id).pluck(:team_id) - [teams(:mentor_cadre).id])] } }

    assert_redirected_to person_path(@target)
    assert_not PersonTeam.have_team(teams(:mentor_cadre).id, @target.id)
  end

  private

  def build_position(title, **attributes)
    Position.create!(
      {
        title: title,
        active: true,
        awards_eligible: false,
        awards_auto_grant: false,
        awards_grants_service_year: false,
        count_hours: true
      }.merge(attributes)
    )
  end
end

# rubocop:enable Style/ClassAndModuleChildren
