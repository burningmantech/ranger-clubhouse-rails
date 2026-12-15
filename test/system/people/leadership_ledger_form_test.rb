# frozen_string_literal: true

require "application_system_test_case"

class People::LeadershipLedgerFormTest < ApplicationSystemTestCase
  include PersonTestFactory
  include TimesheetAdminTestHelper # ensure_role / grant_role

  setup do
    ensure_role(Role::ADMIN, "Admin")
    ensure_role(Role::EVENT_MANAGEMENT, "Event Management")

    @admin = create_person("LedgerBoss")
    grant_role(@admin, Role::ADMIN)
    grant_role(@admin, Role::EVENT_MANAGEMENT)

    @cadre = teams(:mentor_cadre)
    @team_member = create_person("CadreMember")
    @outsider = create_person("Wanderer", status: Person::INACTIVE)
    PersonTeam.where(team_id: @cadre.id).delete_all
    PersonTeam.create!(person_id: @team_member.id, team_id: @cadre.id)

    sign_in(@admin)
  end

  test "choosing a team fills Rangers, Find by Callsign picks an outsider, changing year updates cycle, and save lands on ledger" do
    visit people_leadership_ledger_path
    click_link "Add Member"

    assert_selector "h1#leadership-member-header", text: "Add Leadership Member"

    # Typing a handle before changing the team proves frame-refresh preserves other fields.
    fill_in "Handle", with: "Temporary Handle"

    select @cadre.title, from: "Team"
    assert_selector "select[name='leadership_member[person_id]'] optgroup[label='Current Team Members'] option",
                    text: "CadreMember", wait: 5
    assert_equal "Temporary Handle", find_field("Handle").value

    # Find by Callsign adds and selects someone who is not on the team.
    find("button[aria-label='Find by Callsign: the Ranger for this record']").click
    lookup = "leadership-member-lookup-input"
    fill_in lookup, with: "wan"
    assert_selector "[role=option]", text: "Wanderer", wait: 5
    find_by_id(lookup).send_keys(:arrow_down, :enter)

    assert_equal "Wanderer",
                 find("select[name='leadership_member[person_id]']")
                   .find("optgroup[label='Other Rangers'] option:checked").text

    # Changing the year updates the 40-hours cycle dates without losing the rest of the form.
    fill_in "Year", with: "2024"
    find_field("Year").send_keys(:tab)
    assert_selector "turbo-frame#leadership-member-cycle", text: "(November 1, 2023 to August 25, 2024)", wait: 5

    # Clear handle, fill season start and save.
    fill_in "Handle", with: ""
    fill_in "Event Cycle Start", with: Date.new(2024, 1, 15)
    click_button "Save Member"

    assert_text "Member added."
    assert_selector "section#ledger-team-#{@cadre.id} tbody th", text: "Wanderer"
  end
end
