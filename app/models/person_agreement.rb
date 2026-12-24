# frozen_string_literal: true

# One signed agreement for a person and year (LIFETIME_YEAR for lifetime
# agreements). Existence means signed; removing a signature deletes the row.
# Agreements writes the "agreement-signature" action log itself, so this model
# leaves audit_model at its default of false.
class PersonAgreement < ApplicationRecord
  self.table_name = "person_agreement"

  LIFETIME_YEAR = 0

  belongs_to :person
  belongs_to :signed_by, class_name: "Person", optional: true

  validates :agreement_tag, presence: true, uniqueness: { scope: [:person_id, :year] }
  validates :year, presence: true, numericality: { only_integer: true, greater_than_or_equal_to: LIFETIME_YEAR }

  # Agreement tags this person signed for the given year or for life.
  def self.signed_tags(person_id, year)
    where(person_id:, year: [LIFETIME_YEAR, year].uniq).pluck(:agreement_tag).to_set
  end

  # Ids among person_ids who signed tag for year (pass LIFETIME_YEAR for
  # lifetime agreements).
  def self.signed_person_ids(tag, year, person_ids)
    return Set.new if person_ids.blank?

    where(agreement_tag: tag, year:, person_id: person_ids).pluck(:person_id).to_set
  end
end
