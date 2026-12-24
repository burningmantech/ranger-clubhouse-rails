# frozen_string_literal: true

require "test_helper"

# Teams & Positions › Team Documents: who reaches which team's document, the
# list that never carries a document's text, and the read page. The editor's own
# behavior is the shared concern's, pinned by the Trainer Resources test.
class TeamsPositions::TeamDocumentsControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TimesheetAdminTestHelper # ensure_role / grant_role

  setup do
    Rails.cache.clear
    Current.reset

    ensure_role(Role::ADMIN, "Admin")
    ensure_role(Role::EVENT_MANAGEMENT, "Event Management")
    ensure_role(Role::VEHICLE_INFO_UPDATE, "Vehicle Info Update")
    ensure_role(Role::TEAM_RESOURCE_MANAGEMENT, "Team Resource Doc Mgmt")

    @admin = person(:active_ranger)
    @manager = person(:retired_ranger)       # manages @team, holds the role
    @roleless_manager = person(:alpha_ranger) # manages @team, lacks the role

    # Upstream's Ember ops area wanted Event Management of everyone, so every
    # reader here holds it unless a test says otherwise.
    [@admin, @manager, @roleless_manager].each { |person| grant_role(person, Role::EVENT_MANAGEMENT) }
    grant_role(@admin, Role::ADMIN)
    grant_role(@manager, Role::TEAM_RESOURCE_MANAGEMENT)

    @team = teams(:dirt_team)
    @other_team = teams(:operations_team)
    TeamManager.create!(team_id: @team.id, person_id: @manager.id)
    TeamManager.create!(team_id: @team.id, person_id: @roleless_manager.id)
  end

  teardown do
    Current.reset
    Rails.cache.clear
  end

  # --- who gets in ---------------------------------------------------------

  test "an admin is offered every team" do
    sign_in_as(@admin)
    get teams_positions_team_documents_path

    assert_response :success
    assert_select "h1", /Team Documents/
    assert_match "You can open the document of any of the #{Team.count} teams.", response.body
    assert_select "a[href=?]", teams_positions_team_document_path(@other_team)
  end

  test "a manager holding the role is offered only the teams they manage" do
    sign_in_as(@manager)
    get teams_positions_team_documents_path

    assert_response :success
    assert_match "You manage 1 team.", response.body
    assert_select "a[href=?]", teams_positions_team_document_path(@team)
    assert_select "a[href=?]", teams_positions_team_document_path(@other_team), count: 0
  end

  # Upstream's Ember route for the page (ops) turned away anyone without Event
  # Management or Vehicle Info Update before the role was ever asked about.
  test "a manager holding the role but not Event Management is turned away" do
    revoke_event_management(@manager)

    sign_in_as(@manager)
    get teams_positions_team_documents_path

    assert_redirected_to me_root_path
    assert_match(/Event Management or Vehicle Info Update/, flash[:error])
  end

  test "Vehicle Info Update opens the page as Event Management does" do
    revoke_event_management(@manager)
    grant_role(@manager, Role::VEHICLE_INFO_UPDATE)

    sign_in_as(@manager)
    get teams_positions_team_document_path(@team)

    assert_response :success
  end

  # The list and the editor answer the same way, with the message that names
  # what is missing -- not the concern's general refusal.
  test "a manager without the role is turned away from the list and the editor alike" do
    sign_in_as(@roleless_manager)

    get teams_positions_team_documents_path
    assert_redirected_to me_root_path
    assert_match(/Team Resource Doc Mgmt/, flash[:error])

    get teams_positions_edit_team_document_path(@team)
    assert_redirected_to me_root_path
    assert_match(/Team Resource Doc Mgmt/, flash[:error])
  end

  test "managing one team does not open another's document" do
    sign_in_as(@manager)

    [-> { get teams_positions_team_document_path(@other_team) },
     -> { get teams_positions_edit_team_document_path(@other_team) },
     -> { post teams_positions_team_document_path(@other_team), params: { document: { body: "<p>Mine now.</p>" } } }].each do |request|
      request.call
      assert_redirected_to me_root_path
      assert_equal "That team's document is not available to you.", flash[:error]
    end
    assert_not Document.exists?(Document.association_for(@other_team))
  end

  # An Admin reaches every team, so one they cannot find has been deleted.
  test "an admin following a link to a deleted team is told it is gone" do
    gone = Team.maximum(:id) + 1

    sign_in_as(@admin)
    get "/teams-positions/team-documents/#{gone}/edit"

    assert_redirected_to teams_positions_team_documents_path
    assert_equal "That team no longer exists.", flash[:error]
  end

  test "a manager holding the role reaches their team's editor" do
    sign_in_as(@manager)
    get teams_positions_edit_team_document_path(@team)

    assert_response :success
    assert_select "lexxy-editor[name=?]", "document[body]"
    # Members read it from their Operational Summary and Agreements pages (Me::TeamDocumentsController).
    assert_match "members read what you write here, from their Operational Summary and Agreements pages.", response.body
    assert_match "renaming the team does not change it", response.body
  end

  test "the menu offers the page to a manager holding the role and to no other manager" do
    sign_in_as(@manager)
    get teams_positions_team_documents_path
    assert_select "#sidebar-drawer-content a[href=?]", teams_positions_team_documents_path

    # Bulk Membership History admits any team manager, so its sidebar is the
    # one a manager without the role can see.
    sign_in_as(@roleless_manager)
    get teams_positions_bulk_membership_history_path
    assert_response :success
    assert_select "#sidebar-drawer-content a[href=?]", teams_positions_team_documents_path, count: 0
  end

  # --- the list ------------------------------------------------------------

  test "each row says who last saved its document, or that there is none" do
    write_document(@team, by: @manager)

    sign_in_as(@admin)
    get teams_positions_team_documents_path

    assert_response :success
    assert_select "#team-#{@team.id}", text: /Updated .+ by #{@manager.callsign}/
    assert_select "#team-#{@other_team.id}", text: /No document yet/
    assert_select "#team-#{@other_team.id} .badge", count: 0
  end

  # A team document can run to megabytes, and the list shows none of it.
  test "the list never loads a document's text" do
    write_document(@team, body: "<p>Never on the list.</p>")

    sign_in_as(@admin)
    assert_queries_match(/`document`\.`association_key` (=|IN)/) do
      assert_no_queries_match(/`document`\.(\*|`body`)/) do
        get teams_positions_team_documents_path
      end
    end

    assert_response :success
    assert_no_match "Never on the list.", response.body
  end

  # --- reading -------------------------------------------------------------

  test "a team's document is shown as authored, with the way to edit it" do
    write_document(@team, body: "<h2>Before your first shift</h2><ul><li>Bring a radio</li></ul>", by: @manager)

    sign_in_as(@manager)
    get teams_positions_team_document_path(@team)

    assert_response :success
    assert_select "h1", /#{@team.title}/
    assert_select ".lexxy-content h2", text: "Before your first shift"
    assert_select ".lexxy-content li", text: "Bring a radio"
    assert_select "a[href=?]", teams_positions_edit_team_document_path(@team)
    assert_select "p.text-stone-muted", text: /Last updated .+ by\s+#{@manager.callsign}\./m
  end

  # Documents written through Clubhouse 2 never passed this app's editor, which
  # is the only place the body was cleaned before.
  test "a document written elsewhere is cleaned before it is shown" do
    write_document(@team, body: %(<p>Read <strong>this</strong>.</p><img src="x" onerror="alert(1)"><script>alert(2)</script>))

    sign_in_as(@manager)
    get teams_positions_team_document_path(@team)

    assert_response :success
    assert_select ".lexxy-content strong", text: "this"
    assert_select ".lexxy-content script", count: 0
    assert_select ".lexxy-content [onerror]", count: 0
  end

  test "a team with no document offers to write one" do
    sign_in_as(@manager)
    get teams_positions_team_document_path(@team)

    assert_response :success
    assert_match "No team document has been written for #{@team.title} yet.", response.body
    assert_select "a[href=?]", teams_positions_edit_team_document_path(@team), text: /Write the Document/
  end

  # --- writing -------------------------------------------------------------

  test "a first document is filed under the team" do
    sign_in_as(@manager)

    assert_difference "Document.count", 1 do
      post teams_positions_team_document_path(@team), params: { document: { body: "<p>Read this first.</p>" } }
    end

    assert_redirected_to teams_positions_team_document_path(@team)
    assert_equal "Team document created.", flash[:success]

    document = Document.find_by(association_type: Document::TYPE_TEAM, association_key: @team.id)
    assert_equal "DIRT Team Document", document.description
    assert_equal "<p>Read this first.</p>", document.body
    assert_equal @manager.id, document.person_create_id
  end

  # A form opened before the first save landed -- another manager's, or this
  # one's after Back -- edits the document now there instead of being refused.
  test "a second first-save edits the document the first one created" do
    sign_in_as(@manager)
    post teams_positions_team_document_path(@team), params: { document: { body: "<p>First.</p>" } }

    assert_no_difference "Document.count" do
      post teams_positions_team_document_path(@team), params: { document: { body: "<p>Second.</p>" } }
    end

    assert_redirected_to teams_positions_team_document_path(@team)
    assert_equal "<p>Second.</p>", Document.find_by(Document.association_for(@team)).body
  end

  test "deleting the document leaves the team without one" do
    write_document(@team)

    sign_in_as(@manager)

    assert_difference "Document.count", -1 do
      delete teams_positions_team_document_path(@team)
    end

    assert_redirected_to teams_positions_team_document_path(@team)
    assert_equal "Team document deleted.", flash[:success]
  end

  private

  def write_document(team, body: "<p>Read this first.</p>", by: @admin)
    Document.create!(**Document.association_for(team), description: team.build_resource_title, body:,
                     person_create_id: by.id, person_update_id: by.id)
  end

  def revoke_event_management(person)
    PersonRole.where(person_id: person.id, role_id: Role::EVENT_MANAGEMENT).delete_all
    RoleManager.purge_person(person.id.to_s)
  end
end
