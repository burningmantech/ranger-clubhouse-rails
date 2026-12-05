# frozen_string_literal: true

# Support files load by name, and these three sort after this one.
require_relative "alpha_position_test_helper"
require_relative "person_test_factory"
require_relative "training_slot_test_helper"

# A Cheetah Cub season for the tests of Mentoring › Cheetah Cubs: the two
# positions, a Cub shift with the Cheetah shift that overlaps it, and the
# people on each. The clock is the caller's (travel_to).
module CheetahCubTestHelper
  include AlphaPositionTestHelper
  include TrainingSlotTestHelper
  include PersonTestFactory

  CUB_YEAR = 2026

  def setup_cheetah_cub_season
    setup_cheetah_position
    setup_cheetah_cub_position

    @cub_slot = cub_shift(29)
    @cheetah_slot = cheetah_shift(29)

    @ferrous = cheetah("Ferrous", signed_up_for: @cheetah_slot)
    @cinder = cheetah("Cinder", signed_up_for: @cheetah_slot)
    @marmot = cub("Marmot", @cub_slot)
    @hubcap = cub("Hubcap", @cub_slot)
  end

  def cub_shift(day, year: CUB_YEAR, **options)
    create_slot(@cheetah_cub_position, begins: Time.zone.local(year, 8, day, 10, 0, 0),
                                       ends: Time.zone.local(year, 8, day, 14, 0, 0), description: "Cheetah Cub", max: 2, **options)
  end

  def cheetah_shift(day, from: 8, to: 14, year: CUB_YEAR, **options)
    create_slot(@cheetah_position, begins: Time.zone.local(year, 8, day, from, 30, 0),
                                   ends: Time.zone.local(year, 8, day, to, 30, 0), description: "Mentor - Cheetah", max: 2, **options)
  end

  def cheetah(callsign, signed_up_for: nil)
    person = create_person(callsign)
    PersonPosition.create!(person_id: person.id, position_id: Position::CHEETAH)
    sign_up(person, signed_up_for) if signed_up_for
    person
  end

  def cub(callsign, slot, status: Person::RETIRED)
    person = create_person(callsign, status:)
    PersonPosition.create!(person_id: person.id, position_id: Position::CHEETAH_CUB)
    sign_up(person, slot)
    person
  end

  def cub_walk(person, mentor, status, notes: nil, year: CUB_YEAR)
    PersonMentor.create!(person_id: person.id, mentor_id: mentor.id, mentor_year: year,
                         position_id: Position::CHEETAH_CUB, status:, notes:)
  end

  # A row as a page drawn just now would send it: `was` is what is stored.
  def cub_row(person, mentor: nil, status: PersonMentor::STATUS_PENDING, notes: "", was: cub_was(person))
    CheetahCubs::Row.new(person_id: person.id, mentor_id: mentor&.id, status:, notes:, was:)
  end

  # The fingerprint a page draws into a Cub's row.
  def cub_was(person, year: CUB_YEAR)
    walk = walk_of(person, year:)
    CheetahCubs.fingerprint(walk&.mentor_id, walk&.status, walk&.notes)
  end

  def walk_of(person, year: CUB_YEAR)
    PersonMentor.find_by(person_id: person.id, mentor_year: year, position_id: Position::CHEETAH_CUB)
  end
end
