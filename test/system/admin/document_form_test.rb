# frozen_string_literal: true

require "application_system_test_case"

# The document form's type decides which of three fields asks what the document
# belongs to (document_association_controller.js). They share one name, so a
# hidden one must never win over the one on screen.
class Admin::DocumentFormTest < ApplicationSystemTestCase
  include TimesheetAdminTestHelper # ensure_role / grant_role
  include RichTextEditorTestHelper

  setup do
    @admin = person(:auditor_ranger)
    ensure_role(Role::ADMIN, "Admin")
    grant_role(@admin, Role::ADMIN)
    @team = teams(:dirt_team)

    sign_in(@admin)
  end

  test "the type shows the field it needs, and only that field is sent" do
    visit new_admin_document_path
    wait_for_rich_text_editor

    assert_no_field "Tag"
    assert_no_field "Team"

    select "Team Document", from: "Type"
    select @team.title, from: "Team"
    assert_no_field "Tag"

    select "Bookmark", from: "Type"
    assert_no_field "Team"
    fill_in "Tag", with: "gate"
    fill_in "One-Line Description", with: "Gate links"
    type_into_rich_text_editor("Links")
    click_on "Save Document"

    assert_text "“Gate links” created."
    assert_equal [["bookmark", "gate"]], Document.where(description: "Gate links").pluck(:association_type, :association_key)
  end

  test "a refused team is asked for again, in its own field" do
    Document.create!(**Document.association_for(@team), description: "The first", body: "<p>Text</p>",
                     person_create_id: @admin.id, person_update_id: @admin.id)

    visit new_admin_document_path
    wait_for_rich_text_editor

    select "Team Document", from: "Type"
    select @team.title, from: "Team"
    fill_in "One-Line Description", with: "The second"
    type_into_rich_text_editor("Text")
    click_on "Save Document"

    assert_text "That team already has a document."
    assert_field "Team", with: @team.id.to_s
  end
end
