# frozen_string_literal: true

# Versioned wording (prompt and help text) for the five fixed volunteer
# application questions. One version is active at a time, and new web
# applications record which version was active when they were created.
#
# A version that applications have answered is locked against edits and
# deletion so historical answers remain paired with the wording the applicant
# saw. Copy a locked version to create an editable draft.
class ProspectiveQuestionnaire < ApplicationRecord
  self.table_name = "prospective_questionnaire"
  self.audit_model = true

  QuestionWording = Data.define(:prompt, :help_text)

  # The five fixed questions, in the order the application asks them.
  # Structure is fixed in code; this model stores wording only.
  QUESTIONS = [
    {
      key: "why_volunteer",
      title: "Why Become a Ranger",
      supports_year: false
    },
    {
      key: "handles",
      title: "Callsigns",
      supports_year: false
    },
    {
      key: "known_rangers",
      title: "Rangers You Know",
      supports_year: false
    },
    {
      key: "known_applicants",
      title: "Other Applicants You Know",
      supports_year: true
    },
    {
      key: "contact_details",
      title: "Contact Details",
      supports_year: false
    }
  ].freeze

  QUESTION_KEYS = QUESTIONS.map { |question| question[:key] }.freeze
  QUESTIONS_BY_KEY = QUESTIONS.index_by { |question| question[:key] }.freeze

  FORM_ATTRIBUTES = QUESTION_KEYS.flat_map { |key| [:"#{key}_prompt", :"#{key}_help_text"] }.freeze

  TITLE_LIMIT = 255

  belongs_to :created_by_person, class_name: "Person", optional: true
  belongs_to :updated_by_person, class_name: "Person", optional: true
  has_many :prospective_applications, dependent: :restrict_with_error

  serialize :content, coder: JSON

  attr_accessor :switching_active

  normalizes :title, with: ->(value) { value.to_s.strip }

  before_validation :normalize_content_hash

  validates :title, presence: true, length: { maximum: TITLE_LIMIT }
  validate :prompts_present
  validate :locked_version_cannot_be_edited, on: :update
  validate :single_active_version, unless: :switching_active

  before_destroy :ensure_deletable, prepend: true

  scope :active, -> { where(active: true) }

  class << self
    def active_version
      active.order(:id).first
    end

    def default_content
      QUESTION_KEYS.index_with { { "prompt" => "", "help_text" => "" } }
    end

    # Builds a new unsaved version pre-populated with a copy of the active
    # version's wording.
    def new_from_active
      source = active_version
      new(content: source ? source.normalized_content.deep_dup : default_content, active: false)
    end
  end

  QUESTIONS.each do |question|
    key = question[:key]

    define_method(:"#{key}_prompt") do
      question_prompt(key)
    end

    define_method(:"#{key}_prompt=") do |value|
      write_question_field(key, "prompt", value)
    end

    define_method(:"#{key}_help_text") do
      question_help_text(key)
    end

    define_method(:"#{key}_help_text=") do |value|
      write_question_field(key, "help_text", value)
    end
  end

  def locked?
    persisted? && prospective_applications.exists?
  end

  def deletable?
    persisted? && !active? && !locked?
  end

  def question_prompt(key)
    question_entry(key)["prompt"].to_s
  end

  def question_help_text(key)
    question_entry(key)["help_text"].to_s
  end

  def normalized_content
    raw = content.is_a?(Hash) ? content : {}
    QUESTION_KEYS.index_with do |key|
      entry = raw[key].is_a?(Hash) ? raw[key] : {}
      {
        "prompt" => entry["prompt"].to_s,
        "help_text" => entry["help_text"].to_s
      }
    end
  end

  # Returns the prompt and help text for one fixed question, with {{year}}
  # replaced by the intake year and HTML escaped as plain text (returned as a
  # SafeBuffer so ERB outputs the escaped text without double-escaping).
  def wording_for(key, year: IntakeCycle.year_for)
    question_key = key.to_s
    QUESTIONS_BY_KEY.fetch(question_key)

    resolved_year = (year || IntakeCycle.year_for).to_s
    QuestionWording.new(
      prompt: escape_wording(question_prompt(question_key), resolved_year),
      help_text: escape_wording(question_help_text(question_key), resolved_year)
    )
  end

  # Activates this version and deactivates any currently active version inside
  # one locked transaction so the database is never left with two active
  # versions or none.
  def activate!(person: Current.person)
    self.class.transaction do
      rows = self.class.lock.order(:id).to_a
      target = rows.find { |row| row.id == id }
      raise ActiveRecord::RecordNotFound, "Couldn't find ProspectiveQuestionnaire with 'id'=#{id}" unless target

      if target.active? && rows.count(&:active?) == 1
        reload
        return true
      end

      rows.select(&:active?).each do |other|
        next if other.id == target.id

        other.switching_active = true
        other.audit_reason = "deactivated by activating questionnaire ##{target.id}"
        other.update!(active: false)
      end

      unless target.active?
        target.switching_active = true
        target.audit_reason = "activated questionnaire"
        target.updated_by_person = person if person
        target.update!(active: true)
      end
    end

    reload
    true
  end

  # Creates an inactive copy of this version so a coordinator can edit wording
  # without modifying a locked or live version.
  def duplicate!(person: Current.person)
    self.class.create!(
      title: copy_title,
      active: false,
      content: normalized_content.deep_dup,
      created_by_person: person,
      updated_by_person: person
    )
  end

  private

  def copy_title
    suffix = " (Copy)"
    "#{title.to_s.first(TITLE_LIMIT - suffix.length)}#{suffix}"
  end

  def question_entry(key)
    raw = content.is_a?(Hash) ? content[key.to_s] : nil
    raw.is_a?(Hash) ? raw : {}
  end

  def write_question_field(key, field, value)
    updated = normalized_content.deep_dup
    updated[key][field] = normalize_text(value)
    self.content = updated
  end

  def normalize_text(value)
    value.to_s.gsub("\r\n", "\n").delete("\r").strip
  end

  def normalize_content_hash
    normalized = normalized_content
    self.content = normalized if content != normalized
  end

  def escape_wording(text, year_str)
    interpolated = text.to_s.gsub("{{year}}", year_str)
    ERB::Util.html_escape(String.new(interpolated))
  end

  def prompts_present
    QUESTIONS.each do |question|
      key = question[:key]
      next if question_prompt(key).present?

      errors.add(:"#{key}_prompt", "#{question[:title]} prompt can't be blank.")
    end
  end

  def locked_version_cannot_be_edited
    return unless locked?
    return unless will_save_change_to_title? || will_save_change_to_content?

    errors.add(:base, "This version is locked because applications have been submitted with it. Copy it to a new version to make changes.")
  end

  def single_active_version
    other_active = self.class.active
    other_active = other_active.where.not(id:) if persisted?

    if active? && other_active.exists?
      errors.add(:active, "Only one questionnaire version can be active at a time.")
    elsif !active? && persisted? && active_in_database && !other_active.exists?
      errors.add(:active, "At least one questionnaire version must remain active.")
    end
  end

  def ensure_deletable
    if active?
      errors.add(:base, "The active version cannot be deleted. Activate another version first.")
      throw :abort
    end

    if locked?
      errors.add(:base, "This version cannot be deleted because applications have been submitted with it.")
      throw :abort
    end
  end
end
