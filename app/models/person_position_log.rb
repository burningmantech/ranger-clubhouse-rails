# frozen_string_literal: true

# PersonPositionLog tracks the history of position grants and revocations for people.
# Each record represents when a person was granted a position and optionally when it was revoked.
class PersonPositionLog < ApplicationRecord
  self.table_name = "person_position_log"

  # Relationships
  belongs_to :person
  belongs_to :position

  # Validations
  validates :person_id, :position_id, :joined_on, presence: true
  validate :left_on_must_be_after_joined_on

  # Log a position grant
  # @param position_id [Integer]
  # @param person_id [Integer]
  def self.add_person(position_id, person_id)
    create!(
      person_id: person_id,
      position_id: position_id,
      joined_on: Current.time
    )
  end

  # Log a position revoke by setting left_on to today
  # @param position_id [Integer]
  # @param person_id [Integer]
  def self.remove_person(position_id, person_id)
    where(person_id: person_id, position_id: position_id, left_on: nil).update_all(left_on: Current.time)
  end

  def left_on=(value)
    super(value.presence)
  end

  private

  def left_on_must_be_after_joined_on
    return if left_on.blank? || joined_on.blank?

    if left_on < joined_on
      errors.add(:left_on, "The left on date must be on or after the joined on date.")
    end
  end
end
