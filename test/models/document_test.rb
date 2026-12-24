# frozen_string_literal: true

require "test_helper"

class DocumentTest < ActiveSupport::TestCase
  # ----------------------------------------------------------- validation

  test "a tag already in use within its type is refused, and another type may share it" do
    build_document(association_key: "taken-tag").save!
    duplicate = build_document(association_key: "taken-tag")

    assert_not duplicate.valid?
    assert_includes duplicate.errors[:association_key], "Tag has already been taken."
    assert_predicate build_document(association_type: Document::TYPE_AGREEMENT, association_key: "taken-tag"), :valid?
  end

  test "a tag with a space in it is refused" do
    document = build_document(association_key: "not a tag")

    assert_not document.valid?
    assert_includes document.errors[:association_key], "The tag may not contain spaces."
  end

  test "a document needs a type, and a team, a position, or a tag to go with it" do
    [nil, "", "poster"].each do |association_type|
      assert_equal ["Choose a document type."], errors_for(association_type:)
    end

    assert_equal ["Tag can't be blank."], errors_for(association_type: Document::TYPE_CONTENT, association_key: "")
    assert_equal ["Choose a team."], errors_for(association_type: Document::TYPE_TEAM, association_key: "")
    assert_equal ["Choose a position."], errors_for(association_type: Document::TYPE_POSITION, association_key: nil)
  end

  test "a team has one document, and it must be a team that exists" do
    team = teams(:dirt_team)
    build_document(**Document.association_for(team)).save!

    assert_equal ["That team already has a document."], errors_for(**Document.association_for(team))
    assert_equal ["That team no longer exists."],
                 errors_for(association_type: Document::TYPE_TEAM, association_key: Team.maximum(:id) + 1)
  end

  # Deleting a team leaves its document in Admin › Documents, still editable.
  test "a document whose team is gone can still be edited" do
    team = Team.create!(title: "Short Lived", type: Team::TYPE_TEAM, branch: Team::BRANCH_NONE)
    document = build_document(**Document.association_for(team))
    document.save!
    team.destroy!

    assert document.reload.update(description: "Kept for its text")
  end

  test "a bookmark's tag is one its address can carry" do
    ["has.a.dot", "a/slash"].each do |association_key|
      assert_equal ["A bookmark's tag may hold only letters, digits, hyphens, and underscores."],
                   errors_for(association_type: Document::TYPE_BOOKMARK, association_key:)
    end
  end

  # More than the column holds has to come back as a message beside the field,
  # not as an error page that loses everything else the writer had typed.
  test "a tag or description longer than the column holds is refused" do
    document = build_document(association_key: "a" * 256, description: "a" * 192)

    assert_not document.valid?
    assert_includes document.errors[:association_key], "Tag is too long (maximum is 255 characters)."
    assert_includes document.errors[:description], "Description is too long (maximum is 191 characters)."
  end

  # An emptied editor still submits its empty block, and that is present? to
  # Ruby, so a plain presence check lets a document with no text through. The
  # block is not always a paragraph: a tool clicked with nothing typed leaves an
  # empty list, heading, quote, code block or table, and a space typed in bold is
  # wrapped in the bold (each one the editor's own output).
  test "a body with no words in it is refused, whichever editor wrote it" do
    untouched_table = '<p><br></p><figure class="lexxy-content__table-wrapper"><table><tbody><tr>' \
                      '<th class="lexxy-content__table-cell--header"><p><br></p></th><td><p><br></p></td>' \
                      "</tr></tbody></table></figure><p><br></p>"

    ["<p><br></p>", "<p></p>", "<div><br></div>", "<p><br></p>\n<p><br></p>", "<p>&nbsp;</p>", "",
     "<ul><li value=\"1\"></li></ul>", "<ol><li value=\"1\"></li></ol>", "<h2><br></h2>",
     "<blockquote><p><br></p></blockquote>",
     "<pre data-language=\"plain\" data-highlight-language=\"plain\"></pre>",
     untouched_table, "<p><strong> </strong></p>", "<p><em>&nbsp;</em></p>"].each do |body|
      document = build_document(body:)

      assert_equal "", document.body, "stored form of #{body.inspect}"
      assert_not document.valid?, "#{body.inspect} should be refused"
      assert document.errors.added?(:body, :blank), "for #{body.inspect}"
    end
  end

  # Words are content, and so is a divider or an image with none: a document
  # that is one of those has something to show.
  test "a body with anything in it is kept as it arrived" do
    ["<hr>", "<p><br></p><hr><p><br></p>", "<p><img src=\"/a.png\"></p>", "<p>Text</p>",
     "<p><br></p><p>Text</p>", "<div>Text</div>", "<ul><li value=\"1\">Item</li></ul>",
     "<figure class=\"lexxy-content__table-wrapper\"><table><tbody><tr><td><p>Cell</p></td></tr></tbody></table></figure>"].each do |body|
      assert_equal body, Document.new(body:).body
    end
  end

  # ---------------------------------------------------------- referenced?

  test "the tags named in the code are referenced, under the type that reads them" do
    assert_predicate build_document(association_type: Document::TYPE_AGREEMENT, association_key: Document::DEPT_NDA_TAG), :referenced?
    assert_not_predicate build_document(association_key: Document::DEPT_NDA_TAG), :referenced?
    assert_not_predicate build_document(association_key: "a-tag-nothing-reads"), :referenced?
    assert_not_predicate Document.new, :referenced?
  end

  # Each *_TAG constant is a tag some page reads, so each has to carry the badge
  # that says so.
  test "every tag constant is referenced" do
    constants = Document.constants(false).grep(/_TAG\z/).map { |name| Document.const_get(name) }

    assert_equal constants.sort, Document::REFERENCED_TAGS.values.flatten.sort
  end

  # ---------------------------------------------------------- bookmark_slug

  test "a bookmark document knows the address of its kiosk page" do
    assert_equal "kiosk", Document.new(association_type: Document::TYPE_BOOKMARK, association_key: "kiosk").bookmark_slug
  end

  test "a document that is not a bookmark has no kiosk page" do
    assert_nil Document.new(association_type: Document::TYPE_AGREEMENT, association_key: "kiosk").bookmark_slug
    assert_nil Document.new.bookmark_slug
  end

  # The lists that show these links would otherwise fail to build one.
  test "a bookmark tag the address cannot carry has no kiosk page" do
    ["has.a.dot", "", nil].each do |association_key|
      assert_nil Document.new(association_type: Document::TYPE_BOOKMARK, association_key:).bookmark_slug
    end
  end

  # ------------------------------------------------------- listed_for_teams

  test "the teams' documents are listed by team id, without their text" do
    team = teams(:dirt_team)
    build_document(**Document.association_for(team)).save!
    build_document(association_key: teams(:khaki_team).id).save!

    found = Document.listed_for_teams([team, teams(:khaki_team)])

    assert_equal [team.id], found.keys
    assert_raises(ActiveModel::MissingAttributeError) { found[team.id].body }
  end

  private

  def build_document(association_type: Document::TYPE_CONTENT, association_key: "a-tag",
                     description: "A document", body: "<div>Text</div>")
    author = person(:auditor_ranger)
    Document.new(association_type:, association_key:, description:, body:,
                 person_create_id: author.id, person_update_id: author.id)
  end

  def errors_for(**attributes)
    build_document(**attributes).tap(&:validate).errors.map(&:message)
  end
end
