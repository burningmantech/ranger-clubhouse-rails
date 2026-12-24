# frozen_string_literal: true

# A document says what it belongs to in two columns instead of through a tag:
# association_type, and association_key, which holds a team id, a position id
# or a tag name.
#
# document.tag, team.resource_tag and position.resource_tag stay as they are:
# the release serving while this runs still reads them. The next migration drops
# them.
class AddAssociationToDocument < ActiveRecord::Migration[8.1]
  BOOKMARK_PREFIX = "bookmark-"

  # Today's agreement tags, and the name each goes by from here on.
  AGREEMENTS = {
    "behavioral-standards-agreement" => "behavioral-standards",
    "dept-nda" => "dept-nda",
    "motorpool-policy" => "motorpool-policy",
    "personal-vehicle-agreement" => "personal-vehicle-agreement",
    "radio-checkout-agreement" => "radio-checkout-agreement",
    "sandman-affidavit" => "sandman-affidavit"
  }.freeze

  # Read by name, so never a team's or a position's, whatever points at them.
  CONTENT = %w[
    contacts-pnv contacts-ranger dashboard-links-pnv dashboard-links-ranger mvr-form-instructions
  ].freeze

  class MigrationDocument < ActiveRecord::Base
    self.table_name = "document"
  end

  class MigrationTeam < ActiveRecord::Base
    self.table_name = "team"
    self.inheritance_column = nil
  end

  class MigrationPosition < ActiveRecord::Base
    self.table_name = "position"
    self.inheritance_column = nil
  end

  OWNERS = { "team" => MigrationTeam, "position" => MigrationPosition }.freeze
  TAG_LIMIT = 191

  def up
    change_table :document, bulk: true do |t|
      t.column :association_type, "enum('team','position','agreement','bookmark','content')"
      t.string :association_key
      t.index [:association_type, :association_key], unique: true
      t.change_null :tag, true
    end
    MigrationDocument.reset_column_information

    associate_documents
  end

  def down
    MigrationDocument.transaction { restore_tags }

    change_table :document, bulk: true do |t|
      t.remove_index [:association_type, :association_key]
      t.remove :association_type, :association_key
      t.change_null :tag, false
    end
  end

  private

  # update_columns, so no document looks edited by the move.
  def associate_documents
    pointers = OWNERS.transform_values { |model| pointers_of(model) }
    owners = pointers.transform_values(&:to_h)

    filed = MigrationDocument.select(:id, :tag).order(:id).to_h do |document|
      type, key = association(document.tag, owners)
      document.update_columns(association_type: type, association_key: key)
      say "#{document.tag}: #{type} #{key}", true

      name = document.tag.downcase
      if type == "content" && CONTENT.exclude?(name)
        say "WARNING: no team or position points at #{document.tag}, so it is content that no page shows"
      end
      [name, [type, key]]
    end

    warn_of_lost_pointers(pointers, filed)
  end

  # A document belongs to one team or position. Any other that pointed at it
  # showed it until now, and has none from here on.
  def warn_of_lost_pointers(pointers, filed)
    pointers.each do |type, rows|
      rows.each do |name, id|
        next if filed[name] == [type, id]

        say "WARNING: #{type} #{id} pointed at #{name} and has no document now: " \
            "#{filed.key?(name) ? "it went to #{filed[name].join(" ")}" : "there is none by that tag"}"
      end
    end
  end

  # Gives the release before this one the tags it reads. A document still filed
  # where its tag says keeps that tag; one written or refiled since gets the tag
  # its type and key stand for, and its team or position is pointed at it.
  def restore_tags
    owners = OWNERS.transform_values { |model| pointers_of(model).to_h }
    refiled = MigrationDocument.where.not(association_type: nil).select(:id, :tag, :association_type, :association_key)
                               .reject { |document| document.tag && filed_by?(document.tag, document, owners) }

    # Cleared first, since two documents may have swapped tags. Agreements and
    # content can now share a tag: the one the old release reads by it goes first.
    MigrationDocument.where(id: refiled.map(&:id)).update_all(tag: nil)
    refiled.partition { |document| filed_by?(old_tag(document), document, owners) }.flatten.each do |document|
      tag = old_tag(document)
      tag = "#{document.association_type}-document-#{document.id}" if tag.length > TAG_LIMIT || MigrationDocument.exists?(tag:)

      document.update_columns(tag:)
      OWNERS[document.association_type]&.where(id: document.association_key)&.update_all(resource_tag: tag)
      say "#{document.association_type} #{document.association_key}: #{tag}", true
    end
  end

  def filed_by?(tag, document, owners)
    association(tag, owners) == [document.association_type, document.association_key]
  end

  def old_tag(document)
    key = document.association_key
    case document.association_type
    when "agreement" then AGREEMENTS.key(key.downcase) || key
    when "bookmark" then "#{BOOKMARK_PREFIX}#{key}"
    when "content" then key
    else "#{document.association_type}-#{key}-info"
    end
  end

  def association(tag, owners)
    name = tag.downcase
    return ["bookmark", tag[BOOKMARK_PREFIX.length..]] if name.start_with?(BOOKMARK_PREFIX)
    return ["agreement", AGREEMENTS[name]] if AGREEMENTS.key?(name)
    return ["content", name] if CONTENT.include?(name)

    type = owners.keys.find { |owner| owners[owner].key?(name) }
    type ? [type, owners[type][name]] : ["content", tag]
  end

  # Who points at each tag, the lowest id last, which to_h keeps. The pointers
  # were typed by hand, and MariaDB compared them without regard to case or
  # trailing spaces.
  def pointers_of(model)
    model.where.not(resource_tag: [nil, ""]).order(id: :desc).pluck(:resource_tag, :id)
         .map { |tag, id| [tag.strip.downcase, id.to_s] }
  end
end
