# frozen_string_literal: true

# The document, team and position tables with the tag columns DropDocumentTags
# took away, for the migrations that read them. Temporary tables hide the real
# ones from this connection, and leave the test's transaction open where adding
# a column would commit it.
module DocumentTagTestHelper
  TAGGED_TABLES = {
    "document" => <<~SQL.squish,
      id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY, tag VARCHAR(191) UNIQUE,
      association_type ENUM('team','position','agreement','bookmark','content') NULL,
      association_key VARCHAR(255) NULL, UNIQUE (association_type, association_key)
    SQL
    "team" => "resource_tag VARCHAR(255), PRIMARY KEY (id)",
    "position" => "resource_tag VARCHAR(255), PRIMARY KEY (id)"
  }.freeze

  def add_document_tags
    # Read first, or the app's models would take the temporary columns for theirs.
    [Document, Team, Position].each(&:columns_hash)

    TAGGED_TABLES.each do |table, columns|
      Document.connection.execute(
        "CREATE TEMPORARY TABLE `#{table}` (#{columns}) COLLATE utf8mb4_unicode_ci SELECT * FROM `#{table}`"
      )
    end
    reset_migration_columns
  end

  def remove_document_tags
    TAGGED_TABLES.each_key { |table| Document.connection.execute("DROP TEMPORARY TABLE IF EXISTS `#{table}`") }
    reset_migration_columns
  end

  # Points a team or a position at a tag.
  def point(record, tag)
    AddAssociationToDocument::OWNERS[record.class.table_name].where(id: record.id).update_all(resource_tag: tag)
  end

  def insert_document(tag, association_type = nil, association_key = nil)
    AddAssociationToDocument::MigrationDocument.create!(
      tag:, association_type:, association_key:, description: "A document", body: "<p>Text</p>",
      person_create_id: 1, person_update_id: 1,
      created_at: 1.year.ago.change(usec: 0), updated_at: 1.year.ago.change(usec: 0)
    )
  end

  # What a migration's own method said, and the warnings in it.
  def warnings_from(migration, method)
    capture_io { migration.new.send(method) }.first.lines.filter_map { |line| line[/WARNING: (.*)/, 1] }
  end

  private

  def reset_migration_columns
    [AddAssociationToDocument::MigrationDocument, *AddAssociationToDocument::OWNERS.values].each(&:reset_column_information)
  end
end
