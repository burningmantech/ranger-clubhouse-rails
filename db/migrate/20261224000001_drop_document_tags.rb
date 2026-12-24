# frozen_string_literal: true

# Loaded already when both run in one go.
require_relative "20261223000001_add_association_to_document" unless defined?(AddAssociationToDocument)

# The second half of AddAssociationToDocument: every document says what it
# belongs to, and the tags that used to say it go.
#
# Not to be deployed together with AddAssociationToDocument: the release before
# that one reads the tags this drops, while the release with it ignores them.
class DropDocumentTags < AddAssociationToDocument
  # DDL is committed at once here, so a run that died part way left some of it
  # behind: the next run picks up where it stopped.
  def up
    if column_exists?(:document, :tag)
      associate_untyped_documents

      change_table :document, bulk: true do |t|
        t.change_null :association_type, false
        t.change_null :association_key, false
        t.remove :tag
      end
    end

    remove_column :team, :resource_tag, if_exists: true
    remove_column :position, :resource_tag, if_exists: true
  end

  # The columns come back empty. The release before this one ignores them, and
  # AddAssociationToDocument#down fills them in for the one before that.
  def down
    add_column :team, :resource_tag, :string
    add_column :position, :resource_tag, :string

    change_table :document, bulk: true do |t|
      t.string :tag, limit: 191
      t.index :tag, unique: true, name: "document_tag_unique"
      t.change_null :association_type, true
      t.change_null :association_key, true
    end
  end

  private

  # What the release before AddAssociationToDocument saved while that one was
  # taking over: a tag, and nothing that says what the document belongs to.
  def associate_untyped_documents
    MigrationDocument.reset_column_information
    owners = OWNERS.transform_values { |model| pointers_of(model).to_h }

    MigrationDocument.where(association_type: nil).select(:id, :tag).order(:id).each do |document|
      type, key = association(document.tag, owners)
      # Someone found the page empty since, and wrote the document again. The
      # first one is kept where an Admin can read it.
      if MigrationDocument.exists?(association_type: type, association_key: key)
        say "WARNING: #{type} #{key} has another document by now, so #{document.tag} is content that no page shows"
        type = "content"
        key = "#{document.tag}-#{document.id}"
      end

      document.update_columns(association_type: type, association_key: key)
      say "#{document.tag}: #{type} #{key}", true
    end
  end
end
