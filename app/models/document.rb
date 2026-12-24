# frozen_string_literal: true

class Document < ApplicationRecord
  self.table_name = "document"
  self.audit_model = true

  # Replaced by association_type and association_key. The next migration drops it.
  self.ignored_columns += ["tag"]

  # What a document belongs to. association_key holds the id of the team or the
  # position, or the tag name of anything else. The first two are the names of
  # their tables (association_for).
  TYPE_TEAM = "team"
  TYPE_POSITION = "position"
  TYPE_AGREEMENT = "agreement"
  # The link lists the kiosks show, and the only documents readable without
  # signing in.
  TYPE_BOOKMARK = "bookmark"
  TYPE_CONTENT = "content"

  TYPE_LABELS = {
    TYPE_TEAM => "Team Document",
    TYPE_POSITION => "Position Document",
    TYPE_AGREEMENT => "Agreement",
    TYPE_BOOKMARK => "Bookmark",
    TYPE_CONTENT => "Content"
  }.freeze

  RECORD_TYPES = [TYPE_TEAM, TYPE_POSITION].freeze

  # Agreement tags
  BEHAVIORAL_STANDARDS_AGREEMENT_TAG = "behavioral-standards"
  DEPT_NDA_TAG = "dept-nda"
  MOTORPOOL_POLICY_TAG = "motorpool-policy"
  PERSONAL_VEHICLE_AGREEMENT_TAG = "personal-vehicle-agreement"
  RADIO_CHECKOUT_AGREEMENT_TAG = "radio-checkout-agreement"
  SANDMAN_AFFIDAVIT_TAG = "sandman-affidavit"

  # Content tags
  MVR_FORM_INSTRUCTIONS_TAG = "mvr-form-instructions"
  DASHBOARD_LINKS_RANGER_TAG = "dashboard-links-ranger"
  DASHBOARD_LINKS_PNV_TAG = "dashboard-links-pnv"
  CONTACTS_RANGER_TAG = "contacts-ranger"
  CONTACTS_PNV_TAG = "contacts-pnv"

  # The tags the code reads by name. Renaming one breaks whatever reads it.
  REFERENCED_TAGS = {
    TYPE_AGREEMENT => [
      BEHAVIORAL_STANDARDS_AGREEMENT_TAG, DEPT_NDA_TAG, MOTORPOOL_POLICY_TAG,
      PERSONAL_VEHICLE_AGREEMENT_TAG, RADIO_CHECKOUT_AGREEMENT_TAG, SANDMAN_AFFIDAVIT_TAG
    ],
    TYPE_CONTENT => [
      MVR_FORM_INSTRUCTIONS_TAG, DASHBOARD_LINKS_RANGER_TAG, DASHBOARD_LINKS_PNV_TAG,
      CONTACTS_RANGER_TAG, CONTACTS_PNV_TAG
    ]
  }.freeze

  # What a bookmark's address can carry. The bookmark route spells the same rule
  # out again -- routes are drawn before the models are loaded, so it cannot ask
  # here.
  BOOKMARK_SLUG_FORMAT = /\A[A-Za-z0-9_-]+\z/

  # What a list of documents needs to draw a row. The body is left out on
  # purpose: it is the largest column by far, and a list would carry every
  # document's full text to show none of it.
  LIST_COLUMNS = %w[
    id association_type association_key description refresh_time
    created_at updated_at person_create_id person_update_id
  ].freeze

  # Associations
  belongs_to :person_create, class_name: "Person", optional: true
  belongs_to :person_update, class_name: "Person", optional: true

  # Validations
  validates :association_type, inclusion: { in: TYPE_LABELS.keys, message: "Choose a document type." }
  validates :association_key,
            presence: { message: ->(document, _) { document.record_type? ? "Choose a #{document.association_type}." : "Tag can't be blank." } },
            uniqueness: { scope: :association_type,
                          message: ->(document, _) { document.record_type? ? "That #{document.association_type} already has a document." : "Tag has already been taken." } },
            if: :association_type?
  validates :association_key,
            format: { with: BOOKMARK_SLUG_FORMAT, allow_blank: true,
                      message: "A bookmark's tag may hold only letters, digits, hyphens, and underscores." },
            if: -> { association_type == TYPE_BOOKMARK }
  validates :description, presence: true
  validates :body, presence: true
  validates :refresh_time, numericality: { only_integer: true }, allow_nil: true
  validate :tag_contains_no_spaces
  validate :record_exists, if: -> { record_type? && association_key_changed? }

  # Normalize refresh_time to nil if empty
  normalizes :refresh_time, with: ->(value) { value.presence }

  # An emptied editor submits empty blocks, which are present? to Ruby and would
  # pass the presence check above.
  normalizes :body, with: BLANK_WHEN_EMPTY_RICH_TEXT

  # Callbacks
  after_save :purge_role_cache
  after_destroy :purge_role_cache

  class << self
    # Where the one document a team or a position publishes is filed.
    #
    # @param record [Team, Position]
    # @return [Hash] for find_by and new
    def association_for(record)
      { association_type: record.class.table_name, association_key: record.id }
    end

    # Find all the documents with creator and updater associations. Built for
    # the list, so the rows it returns carry no body -- ask for a document by
    # id when the text itself is needed.
    def find_all
      order(:association_type, :description)
        .includes(:person_create, :person_update)
        .select(LIST_COLUMNS)
    end

    # The documents the teams publish, keyed by team id, with who last saved
    # each -- and, like find_all, without the body, for a list that names
    # documents without showing them.
    #
    # @param teams [Enumerable<Team>]
    # @return [Hash{Integer => Document}]
    def listed_for_teams(teams)
      where(association_type: TYPE_TEAM, association_key: teams.map(&:id))
        .includes(:person_update).select(LIST_COLUMNS)
        .index_by { |document| document.association_key.to_i }
    end

    def find_agreement(tag) = find_by(association_type: TYPE_AGREEMENT, association_key: tag)

    def have_agreement?(tag) = exists?(association_type: TYPE_AGREEMENT, association_key: tag)

    # The text of a content document, or "" when there is none.
    def content_by_tag(tag)
      find_by(association_type: TYPE_CONTENT, association_key: tag)&.body || ""
    end
  end

  # Does the document belong to a team or a position, rather than go by a tag?
  def record_type? = RECORD_TYPES.include?(association_type)

  # Is this a document the code reads by name?
  def referenced? = REFERENCED_TAGS.fetch(association_type, []).include?(association_key)

  # The kiosk page's address for this document, or nil when it is not a bookmark
  # document. A tag carrying anything the address cannot hold -- a dot, a slash --
  # also answers nil, rather than failing to build a link.
  def bookmark_slug
    association_key if association_type == TYPE_BOOKMARK && association_key&.match?(BOOKMARK_SLUG_FORMAT)
  end

  private

  def tag_contains_no_spaces
    errors.add(:association_key, "The tag may not contain spaces.") if association_key&.include?(" ")
  end

  def record_exists
    return if association_key.blank? || association_type.classify.constantize.exists?(association_key)

    errors.add(:association_key, "That #{association_type} no longer exists.")
  end

  # Whether the dept-nda agreement exists decides whether an unsigned-NDA person
  # keeps their Event Management roles (RoleManager#retrieve_roles), and role
  # sets are cached per person with no expiry. What the document was before the
  # save counts too: it may have just stopped being the NDA.
  def purge_role_cache
    nda = [TYPE_AGREEMENT, DEPT_NDA_TAG]
    return unless [association_type, association_key] == nda ||
                  [association_type_before_last_save, association_key_before_last_save] == nda

    RoleManager.purge_all
  end
end
