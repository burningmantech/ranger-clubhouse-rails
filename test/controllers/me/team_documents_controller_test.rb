# frozen_string_literal: true

require "test_helper"

class Me::TeamDocumentsControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TeamDocumentTestHelper

  setup do
    @person = person(:active_ranger)
    sign_in_as(@person)
    # person_team.yml puts active_ranger on khaki_team and not on dirt_team.
    @team = teams(:khaki_team)
  end

  test "a member reads their team's document" do
    publish_team_document(@team, body: "<p>Khaki hands out the radios.</p><script>alert(1)</script>")

    get me_team_document_path(@team)

    assert_response :success
    assert_select ".lexxy-content script", count: 0
    assert_select ".lexxy-content", text: /Khaki hands out the radios\./
    assert_select "h1", text: /Khaki Delegation Document/
  end

  test "a team the person is not on is not found" do
    publish_team_document(teams(:dirt_team))

    get me_team_document_path(teams(:dirt_team))

    assert_response :not_found
  end

  test "a team with no document says so" do
    get me_team_document_path(@team)

    assert_response :success
    assert_match "Khaki Delegation has not published a team document yet.", response.body
  end

  # Every type shares one key column, so a tag can read the same as a team's id.
  test "another type's document is not the team's, even under the team's id" do
    Document.create!(association_type: Document::TYPE_BOOKMARK, association_key: @team.id, description: "A bookmark",
                     body: "<p>Not for members.</p>", person_create_id: @person.id, person_update_id: @person.id)

    get me_team_document_path(@team)

    assert_response :success
    assert_match "has not published a team document yet", response.body
    assert_no_match "Not for members.", response.body
  end

  test "the operational summary links only the teams that have a document" do
    # PersonEventInfo looks the In-Person Training position up by id.
    Position.create!(id: Position::TRAINING, title: "Training", type: Position::TYPE_TRAINING, active: true)
    publish_team_document(@team)

    get me_operational_summary_path

    assert_response :success
    assert_select "a[href=?]", me_team_document_path(@team), text: /#{@team.title} document/
    assert_select "a[href=?]", me_team_document_path(teams(:council_cadre)), count: 0
  end

  # The sidebar links both pages, so look inside the hero section.
  test "reached from Agreements, the page goes back there" do
    get me_team_document_path(@team, from: "agreements")

    assert_response :success
    assert_select "section[aria-labelledby=team-document-header] a[href=?]", me_agreements_path, text: /Agreements/
    assert_select "section[aria-labelledby=team-document-header] a[href=?]", me_operational_summary_path, count: 0
  end

  test "the page goes back to Operational Summary unless Agreements sent the reader" do
    get me_team_document_path(@team, from: "elsewhere")

    assert_response :success
    assert_select "section[aria-labelledby=team-document-header] a[href=?]", me_operational_summary_path, text: /Operational Summary/
  end
end
