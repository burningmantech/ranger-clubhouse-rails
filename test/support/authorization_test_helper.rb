# frozen_string_literal: true

module AuthorizationTestHelper
  def record_authorization(person, type, year: Current.year,
                           thru: PersonAuthorization::MANUAL,
                           entity_id: PersonAuthorization::NO_ENTITY,
                           authorized_at: nil, authorized_by_id: nil)
    PersonAuthorization.create!(
      person_id: person.is_a?(Integer) ? person : person.id,
      year:,
      authorization_type: type,
      authorized_thru: thru,
      entity_id:,
      authorized_at:,
      authorized_by_id:
    )
  end
end
