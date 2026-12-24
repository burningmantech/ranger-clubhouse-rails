# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261223000001_add_association_to_document.rb")

# The columns are there already, so only the moves out of the tags and back are run.
class AddAssociationToDocumentTest < ActiveSupport::TestCase
  MIGRATION = AddAssociationToDocument
  Row = MIGRATION::MigrationDocument

  setup do
    Row.reset_column_information
    @team = teams(:dirt_team)
    @training = Position.create!(title: "Green Dot Training", type: Position::TYPE_TRAINING, active: true)
  end

  test "each document gets the type and key its tag stood for" do
    point(@team, "DIRT-Team-Info ")
    point(@training, "green-dot-trainer-resources")

    {
      "behavioral-standards-agreement" => ["agreement", "behavioral-standards"],
      "dept-nda" => ["agreement", "dept-nda"],
      "motorpool-policy" => ["agreement", "motorpool-policy"],
      "personal-vehicle-agreement" => ["agreement", "personal-vehicle-agreement"],
      "radio-checkout-agreement" => ["agreement", "radio-checkout-agreement"],
      "sandman-affidavit" => ["agreement", "sandman-affidavit"],
      "bookmark-khaki" => ["bookmark", "khaki"],
      "bookmark-kiosk" => ["bookmark", "kiosk"],
      "contacts-pnv" => ["content", "contacts-pnv"],
      "dashboard-links-ranger" => ["content", "dashboard-links-ranger"],
      "mvr-form-instructions" => ["content", "mvr-form-instructions"],
      "dirt-team-info" => ["team", @team.id.to_s],
      "green-dot-trainer-resources" => ["position", @training.id.to_s],
      "nothing-points-here" => ["content", "nothing-points-here"]
    }.each { |tag, expected| assert_equal expected, moved(tag), tag }
  end

  # Records took the pointer as typed, and the old pages never followed one here.
  test "a document read by name stays one, whatever team points at it" do
    point(@team, "motorpool-policy")

    assert_equal ["agreement", "motorpool-policy"], moved("motorpool-policy")
  end

  test "moving a document does not make it look edited" do
    document = insert("bookmark-kiosk")

    move

    assert_equal [document.updated_at, document.person_update_id], document.reload.values_at(:updated_at, :person_update_id)
  end

  test "a pointer that loses its document is reported, and so is a document no one points at" do
    point(@team, "shared-info")
    point(teams(:khaki_team), "Shared-Info")
    point(@training, "deleted-info")
    insert("shared-info")
    insert("old-team-info")
    insert("contacts-pnv")

    warnings = capture_io { MIGRATION.new.send(:associate_documents) }.first.lines.grep(/WARNING/).map { |line| line[/WARNING: (.*)/, 1] }
    kept, lost = [@team, teams(:khaki_team)].map(&:id).minmax

    assert_equal ["no team or position points at old-team-info, so it is content that no page shows",
                  "position #{@training.id} pointed at deleted-info and has no document now: there is none by that tag",
                  "team #{lost} pointed at shared-info and has no document now: it went to team #{kept}"], warnings.sort
  end

  # ------------------------------------------------------------ rolling back

  test "rolling back leaves a document that never moved alone" do
    point(@team, "dirt-team-info")
    documents = %w[dirt-team-info dept-nda behavioral-standards-agreement Bookmark-Gate mvr-form-instructions loose].map { |tag| insert(tag) }
    move

    assert_no_changes -> { documents.map { |document| document.reload.tag } } do
      restore
    end
  end

  test "rolling back tags a document written since as the old release looks for it" do
    {
      ["agreement", "dept-nda"] => "dept-nda",
      ["agreement", "behavioral-standards"] => "behavioral-standards-agreement",
      ["bookmark", "gate"] => "bookmark-gate",
      ["content", "mvr-form-instructions"] => "mvr-form-instructions",
      ["team", @team.id.to_s] => "team-#{@team.id}-info",
      ["position", @training.id.to_s] => "position-#{@training.id}-info"
    }.map { |(type, key), tag| [insert(nil, type, key), tag] }
     .tap { restore }
     .each { |document, tag| assert_equal tag, document.reload.tag }

    assert_equal "team-#{@team.id}-info", MIGRATION::MigrationTeam.find(@team.id).resource_tag
    assert_equal "position-#{@training.id}-info", MIGRATION::MigrationPosition.find(@training.id).resource_tag
  end

  test "rolling back follows a document to its new team, tag or type" do
    point(@team, "dirt-team-info")
    given_away = insert("dirt-team-info", "team", teams(:khaki_team).id.to_s)
    swapped = [insert("first", "content", "second"), insert("second", "content", "first")]
    retired = insert("dept-nda", "content", "old-nda")

    restore

    assert_equal "team-#{teams(:khaki_team).id}-info", given_away.reload.tag
    assert_equal given_away.tag, MIGRATION::MigrationTeam.find(teams(:khaki_team).id).resource_tag
    assert_equal %w[second first], swapped.map { |document| document.reload.tag }
    assert_equal "old-nda", retired.reload.tag
  end

  # An agreement and a content document can have one tag now. The old release
  # would take either for the agreement.
  test "rolling back gives a shared tag to the document the old release reads by it" do
    content = insert(nil, "content", "dept-nda")
    agreement = insert(nil, "agreement", "dept-nda")
    long = insert(nil, "bookmark", "a" * 200)

    restore

    assert_equal "dept-nda", agreement.reload.tag
    assert_equal "content-document-#{content.id}", content.reload.tag
    assert_equal "bookmark-document-#{long.id}", long.reload.tag
  end

  private

  def insert(tag, association_type = nil, association_key = nil)
    Row.create!(tag:, association_type:, association_key:, description: "A document", body: "<p>Text</p>",
                person_create_id: 1, person_update_id: 1,
                created_at: 1.year.ago.change(usec: 0), updated_at: 1.year.ago.change(usec: 0))
  end

  def point(record, tag) = MIGRATION::OWNERS[record.class.table_name].where(id: record.id).update_all(resource_tag: tag)

  def restore = ActiveRecord::Migration.suppress_messages { MIGRATION.new.send(:restore_tags) }

  def move = ActiveRecord::Migration.suppress_messages { MIGRATION.new.send(:associate_documents) }

  def moved(tag)
    document = insert(tag)
    move
    document.reload.values_at(:association_type, :association_key)
  end
end
