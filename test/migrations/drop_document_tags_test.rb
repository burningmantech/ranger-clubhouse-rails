# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261224000001_drop_document_tags.rb")

# The columns are gone already, so only the filing that comes before the drop is run.
class DropDocumentTagsTest < ActiveSupport::TestCase
  include DocumentTagTestHelper

  setup do
    @team = teams(:dirt_team)
    add_document_tags
  end

  teardown { remove_document_tags }

  test "a document saved during the last deploy is filed by its tag, and the others are left alone" do
    point(@team, "dirt-team-info")
    filed = insert_document("dept-nda", "content", "old-nda")
    late = %w[dirt-team-info bookmark-gate loose].map { |tag| insert_document(tag) }

    assert_empty warnings_from(DropDocumentTags, :associate_untyped_documents)

    assert_equal %w[content old-nda], association_of(filed)
    assert_equal [["team", @team.id.to_s], %w[bookmark gate], %w[content loose]], late.map { |document| association_of(document) }
    assert_equal late.map(&:updated_at), late.map { |document| document.reload.updated_at }
  end

  test "a document written again since keeps the page, and the first one is kept as content" do
    point(@team, "dirt-team-info")
    first = insert_document("dirt-team-info")
    second = insert_document(nil, "team", @team.id.to_s)

    warnings = warnings_from(DropDocumentTags, :associate_untyped_documents)

    assert_equal ["team #{@team.id} has another document by now, so dirt-team-info is content that no page shows"], warnings
    assert_equal ["content", "dirt-team-info-#{first.id}"], association_of(first)
    assert_equal ["team", @team.id.to_s], association_of(second)
  end

  private

  def association_of(document) = document.reload.values_at(:association_type, :association_key)
end
