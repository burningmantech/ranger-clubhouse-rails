# frozen_string_literal: true

# Form object that updates the shared status across every Alpha person_mentor
# row for a given (person_id, mentor_year). Used by the admin mentoring interface.
class PersonMentorStatusForm
  include ActiveModel::Model

  attr_accessor :mentor_year, :status, :person

  validates :mentor_year, presence: true, numericality: { only_integer: true }
  # PersonMentor's own rule would also refuse an ART-only verdict on an Alpha
  # row; this one says so before any row is touched. Pending is refused too:
  # Person › Mentoring lists no pending year, so a year set back to pending
  # would leave the page with no form to change it again.
  validates :status, presence: true, inclusion: { in: PersonMentor::ALPHA_VERDICTS }
  validate :records_must_exist

  def persisted? = false

  def save(actor:)
    return false unless valid?

    # Row by row, not update_all, so each change writes its audit row.
    ApplicationRecord.transaction do
      scope.lock.each do |row|
        row.audit_user_id = actor.id
        row.audit_reason = "mentor status change"
        row.update!(status:)
      end
    end
    true
  rescue ActiveRecord::ActiveRecordError => e
    errors.add(:base, e.message.presence || "Unable to update mentor status.")
    false
  end

  private

  def scope
    PersonMentor.where(person_id: person.id, mentor_year: mentor_year.to_i, position_id: Position::ALPHA)
  end

  def records_must_exist
    return if scope.exists?

    errors.add(:mentor_year, "This person has no mentor records for that mentor year.")
  end
end
