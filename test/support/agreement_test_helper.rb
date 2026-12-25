# frozen_string_literal: true

module AgreementTestHelper
  def record_agreement(person, tag, year: Current.year, signed_at: nil, signed_by_id: nil, agreement_version: nil)
    agreement_year = (tag == Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG) ? PersonAgreement::LIFETIME_YEAR : year
    PersonAgreement.create!(
      person_id: person.is_a?(Integer) ? person : person.id,
      agreement_tag: tag,
      year: agreement_year,
      signed_at:,
      signed_by_id:,
      agreement_version:
    )
  end
end
