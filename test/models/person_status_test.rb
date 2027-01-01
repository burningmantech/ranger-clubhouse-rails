# frozen_string_literal: true

require "test_helper"

class PersonStatusTest < ActiveSupport::TestCase
  test "two changes in the same second answer with the later one" do
    person = person(:retired_ranger)
    stamp = Time.zone.local(2026, 6, 15, 12, 0, 0)
    PersonStatus.create!(person_id: person.id, old_status: Person::ACTIVE, new_status: Person::INACTIVE, created_at: stamp)
    later = PersonStatus.create!(person_id: person.id, old_status: Person::INACTIVE, new_status: Person::RETIRED, created_at: stamp)

    assert_equal later, PersonStatus.find_for_time(person.id, stamp)
    assert_equal later, PersonStatus.find_status_for_ids_time([person.id], stamp)[person.id]
  end
end
