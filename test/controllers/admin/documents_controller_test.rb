# frozen_string_literal: true

require "test_helper"

class Admin::DocumentsControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TimesheetAdminTestHelper

  # The text of the document every test starts with.
  BODY = "<strong>Hello from the test document</strong>"

  setup do
    Rails.cache.clear
    Document.delete_all

    @admin = person(:auditor_ranger)
    @outsider = person(:retired_ranger)

    ensure_role(Role::ADMIN, "Admin")
    grant_role(@admin, Role::ADMIN)

    @document = create_document
  end

  teardown do
    Rails.cache.clear
  end

  # ---------------------------------------------------------------- index

  test "admin sees a row per document" do
    create_document(association_key: "second-doc", description: "Another document")

    sign_in_as(@admin)

    get admin_documents_path

    assert_response :success
    assert_select "h1", text: /Documents/
    assert_select "th[scope=row]", text: /test-doc/
    assert_select "th[scope=row]", text: /second-doc/
    # The description reads under the name, in the same cell.
    assert_select "th[scope=row]", text: /second-doc\s+Another document/
  end

  test "the documents are in a section for each type that has any, sorted by title" do
    create_document(association_key: "second-doc")
    create_document(**Document.association_for(teams(:dirt_team)))

    sign_in_as(@admin)

    get admin_documents_path

    assert_response :success
    sections = css_select("section:has(table)")
    assert_equal ["Content 2", "Team Documents 1"], sections.map { |section| section.at_css("[role=heading]").text.squish }
    assert_equal [2, 1], sections.map { |section| section.css("th[scope=row]").size }
  end

  test "a tag the Clubhouse looks up by name is marked, and a plain tag is not" do
    create_document(association_type: Document::TYPE_AGREEMENT, association_key: Document::SANDMAN_AFFIDAVIT_TAG,
                    description: "A named document")

    sign_in_as(@admin)

    get admin_documents_path

    assert_response :success
    # Two documents, one of them named in the code: only that row is marked.
    # The badge in the callout above the table explains the mark, so the count
    # is taken inside the table.
    assert_select "tbody .badge", text: /Referenced/, count: 1
  end

  test "the refresh minutes of a bookmark are shown, and a document without them says nothing" do
    create_document(association_type: Document::TYPE_BOOKMARK, association_key: "test", refresh_time: 5)

    sign_in_as(@admin)

    get admin_documents_path

    assert_response :success
    # Two documents, and the starting one sets no refresh minutes.
    assert_select "th[scope=row]", text: /Reloads every/, count: 1
    assert_select "th[scope=row]", text: /Reloads every 5 min/
    assert_select "a[href=?]", bookmark_path("test")
  end

  test "a team or position document is listed by its title, and a deleted owner is flagged" do
    create_document(**Document.association_for(teams(:dirt_team)))
    gone = create_document(**Document.association_for(teams(:khaki_team)))
    gone.update_columns(association_key: Team.maximum(:id) + 1)

    sign_in_as(@admin)

    get admin_documents_path

    assert_response :success
    assert_select "th[scope=row] div", text: teams(:dirt_team).title
    assert_select "th[scope=row] .badge", text: "Team deleted"
  end

  test "an empty table says why it is empty" do
    Document.delete_all

    sign_in_as(@admin)

    get admin_documents_path

    assert_response :success
    assert_select "body", text: /No documents have been added yet/
  end

  test "a preview loads on demand rather than with the list" do
    sign_in_as(@admin)

    get admin_documents_path

    assert_response :success
    # The list ships the frame, not the document text.
    assert_select "turbo-frame[src=?]", body_admin_document_path(@document)
    assert_select "body", text: /Hello from the test document/, count: 0
  end

  test "the preview renders the document the way a display page does" do
    sign_in_as(@admin)

    get body_admin_document_path(@document)

    assert_response :success
    assert_select "turbo-frame#document-body-frame-#{@document.id}"
    assert_select "strong", text: "Hello from the test document"
  end

  # ----------------------------------------------------------- authorization

  test "a person without the admin role is turned away" do
    sign_in_as(@outsider)

    get admin_documents_path

    assert_redirected_to me_root_path
  end

  test "a person without the admin role may not read a document body" do
    sign_in_as(@outsider)

    get body_admin_document_path(@document)

    assert_redirected_to me_root_path
  end

  test "a person without the admin role may not reach the write pages" do
    sign_in_as(@outsider)

    get new_admin_document_path
    assert_redirected_to me_root_path

    get edit_admin_document_path(@document)
    assert_redirected_to me_root_path
  end

  test "a person without the admin role may not create, edit, or delete a document" do
    sign_in_as(@outsider)

    assert_no_difference "Document.count" do
      post admin_documents_path, params: {
        document: { association_type: "content", association_key: "sneaky-doc", description: "Not allowed", body: "<div>Text</div>" }
      }
    end
    assert_redirected_to me_root_path

    patch admin_document_path(@document), params: {
      document: { association_type: @document.association_type, association_key: @document.association_key, description: "Not allowed", body: @document.body }
    }
    assert_redirected_to me_root_path
    assert_equal "A test document", @document.reload.description

    assert_no_difference "Document.count" do
      delete admin_document_path(@document)
    end
    assert_redirected_to me_root_path
  end

  # --------------------------------------------------------------- editor

  test "a document is edited with the rich text editor, whatever it holds" do
    carries_more = create_document(association_key: "rich-doc",
                                   body: %(<h4 style="color: red">Heading</h4><table><tr><td>Cell</td></tr></table>))

    sign_in_as(@admin)

    [@document, carries_more].each do |document|
      get edit_admin_document_path(document)

      assert_response :success
      assert_select "lexxy-editor"
      assert_select "textarea#document_body", count: 0
    end
  end

  # Three fields share one name, so only the one for the document's type may be sent.
  test "the form offers the field its type calls for and disables the others" do
    training = Position.create!(title: "Green Dot Training", type: Position::TYPE_TRAINING, active: true)
    trainer = Position.create!(title: "Green Dot Trainer", type: Position::TYPE_TRAINING, active: true)
    team = teams(:dirt_team)

    sign_in_as(@admin)

    get edit_admin_document_path(create_document(**Document.association_for(team)))

    assert_response :success
    assert_select "[data-types=team]:not([hidden]) select[name='document[association_key]']:not([disabled]) option[selected]",
                  text: team.title
    assert_select "[name='document[association_key]']:not([disabled])", count: 1
    assert_select "[data-types=position][hidden] select[disabled]" do
      assert_select "option[value='#{training.id}']"
      # Trainer Resources serves the training, never its trainer position.
      assert_select "option[value='#{trainer.id}']", count: 0
      assert_select "option[selected]", count: 0
    end

    get edit_admin_document_path(@document)

    assert_select "[data-types~=content]:not([hidden]) input[value='test-doc']:not([disabled])"
    assert_select "[name='document[association_key]']:not([disabled])", count: 1
  end

  test "a document whose team is gone keeps it until an Admin picks another" do
    document = create_document(**Document.association_for(teams(:dirt_team)))
    gone = Team.maximum(:id) + 1
    document.update_columns(association_key: gone)

    sign_in_as(@admin)

    get edit_admin_document_path(document)

    assert_response :success
    assert_select "[data-types=team] option[selected][value='#{gone}']", text: "Team deleted"

    patch admin_document_path(document), params: {
      document: { association_type: "team", association_key: gone, description: "Fixed a typo" }
    }

    assert_redirected_to admin_documents_path
    assert_equal ["Fixed a typo", gone.to_s], document.reload.values_at(:description, :association_key)
  end

  test "a position that is no longer a listed training stays selected on its document" do
    position = Position.create!(title: "Green Dot Trainer", type: Position::TYPE_TRAINING, active: true)

    sign_in_as(@admin)

    get edit_admin_document_path(create_document(**Document.association_for(position)))

    assert_select "[data-types=position] option[selected][value='#{position.id}']", text: "Green Dot Trainer"
  end

  # --------------------------------------------------------------- writes

  test "admin creates a document and is recorded as its author" do
    sign_in_as(@admin)

    assert_difference "Document.count", 1 do
      post admin_documents_path, params: {
        document: { association_type: "content", association_key: "new-doc", description: "A new document", body: "<div>Text</div>" }
      }
    end

    assert_redirected_to admin_documents_path

    created = Document.find_by(association_type: "content", association_key: "new-doc")
    assert_equal @admin.id, created.person_create_id
    assert_equal @admin.id, created.person_update_id
  end

  test "admin files a document under a team" do
    team = teams(:dirt_team)
    sign_in_as(@admin)

    post admin_documents_path, params: {
      document: { association_type: "team", association_key: team.id, description: "Team news", body: "<div>Text</div>" }
    }

    assert_redirected_to admin_documents_path
    assert_equal "Team news", Document.find_by(Document.association_for(team)).description
  end

  # Which tags are refused is settled in the model test; this covers the page
  # the person is handed back when one is.
  test "a document the model refuses comes back as a form to fix" do
    sign_in_as(@admin)

    assert_no_difference "Document.count" do
      post admin_documents_path, params: {
        document: { association_type: @document.association_type, association_key: @document.association_key, description: "A duplicate", body: "<div>Text</div>" }
      }
    end

    assert_response :unprocessable_entity
    assert_select "form input#document_association_key"
    # The reason, and everything already typed, both come back.
    assert_select ".text-error", text: /has already been taken/i
    assert_select "input#document_description[value=?]", "A duplicate"
  end

  test "an edit records who made it" do
    @document.update_columns(person_update_id: @outsider.id)

    sign_in_as(@admin)

    patch admin_document_path(@document), params: {
      document: { association_type: @document.association_type, association_key: @document.association_key, description: "A better description", body: @document.body }
    }

    assert_redirected_to admin_documents_path

    @document.reload
    assert_equal "A better description", @document.description
    assert_equal @admin.id, @document.person_update_id
  end

  test "saving a document no one changed leaves its byline alone" do
    @document.update_columns(person_update_id: @outsider.id)

    sign_in_as(@admin)

    patch admin_document_path(@document), params: {
      document: { association_type: @document.association_type, association_key: @document.association_key, description: @document.description, body: @document.body }
    }

    assert_redirected_to admin_documents_path
    assert_equal @outsider.id, @document.reload.person_update_id
  end

  test "an edit that empties the document text is refused" do
    sign_in_as(@admin)

    patch admin_document_path(@document), params: {
      document: { association_type: @document.association_type, association_key: @document.association_key, description: @document.description, body: "" }
    }

    assert_response :unprocessable_entity
    assert_equal BODY, @document.reload.body
  end

  test "admin deletes a document" do
    sign_in_as(@admin)

    assert_difference "Document.count", -1 do
      delete admin_document_path(@document)
    end

    assert_redirected_to admin_documents_path
  end

  private

  # Documents are created here rather than in a fixture file: a fixture would
  # exist for every test in the suite, and the presence of some tags changes
  # what roles a person holds.
  def create_document(association_type: Document::TYPE_CONTENT, association_key: "test-doc",
                      description: "A test document", body: BODY, refresh_time: nil)
    Document.create!(association_type:, association_key:, description:, body:, refresh_time:,
                     person_create_id: @admin.id, person_update_id: @admin.id)
  end
end
