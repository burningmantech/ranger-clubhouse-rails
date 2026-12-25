# frozen_string_literal: true

# One vehicle authorization for a person and year, recording how it was granted
# (manual, automatic, team, position, or shift sign-up), by whom, and when.
# Existence means authorized; revoking or losing the source deletes the row.
class PersonAuthorization < ApplicationRecord
  self.table_name = "person_authorization"
  self.audit_model = true

  NO_ENTITY = 0

  PERSONAL_VEHICLE = "personal-vehicle"
  ORG_VEHICLE_INSURANCE = "org-vehicle-insurance"
  MVR_ELIGIBLE = "mvr-eligible"

  MANUAL = "manual"
  AUTOMATIC = "automatic"
  THRU_SIGNUP = "thru-signup"
  THRU_POSITION = "thru-position"
  THRU_TEAM = "thru-team"

  ALLOWED_SOURCES = {
    MVR_ELIGIBLE => [MANUAL, THRU_SIGNUP, THRU_POSITION, THRU_TEAM].freeze,
    PERSONAL_VEHICLE => [MANUAL, THRU_POSITION, THRU_TEAM].freeze,
    ORG_VEHICLE_INSURANCE => [MANUAL, AUTOMATIC].freeze
  }.freeze

  TYPES = ALLOWED_SOURCES.keys.freeze

  belongs_to :person
  belongs_to :authorized_by, class_name: "Person", optional: true

  validates :authorization_type, inclusion: { in: TYPES }
  validates :authorized_thru, presence: true
  validates :year, presence: true, numericality: { only_integer: true, greater_than: 0 }
  validates :entity_id, numericality: { only_integer: true, greater_than_or_equal_to: NO_ENTITY }
  validate :authorized_thru_allowed_for_type

  # Authorization types this person holds for the given year.
  def self.types_for(person_id, year)
    where(person_id:, year:).distinct.pluck(:authorization_type).to_set
  end

  # Ids among person_ids holding an authorization of type for year.
  def self.person_ids_with(type, year, person_ids)
    return Set.new if person_ids.blank?

    where(authorization_type: type, year:, person_id: person_ids).distinct.pluck(:person_id).to_set
  end

  private

  def authorized_thru_allowed_for_type
    return if authorized_thru.blank?

    allowed = ALLOWED_SOURCES[authorization_type]
    return unless allowed
    return if allowed.include?(authorized_thru)

    errors.add(:authorized_thru, :inclusion)
  end
end
