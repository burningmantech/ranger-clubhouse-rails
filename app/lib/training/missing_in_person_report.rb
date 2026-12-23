# frozen_string_literal: true

# Everyone with an on-playa shift still ahead of them in a year who has neither
# passed In-Person Training nor signed up for it: who InPersonTrainingReminderJob
# reminds. It asks where the shift is, not whether it needs training (the owner's
# ruling of 2026-12-22), so it lists people Training::UntrainedPeopleReport does
# not.
class Training::MissingInPersonReport
  ON_PLAYA_VENUES = [Slot::VENUE_EVENT_SEASON, Slot::VENUE_MULTISITE].freeze
  IN_PERSON_POSITION_IDS = [Position::TRAINING, Position::TRAINER].freeze

  # art: whether they are signed up for an ART, which does not count.
  Row = Data.define(:person, :art)

  # @param year [Integer]
  # @return [Array<Row>] by callsign
  def self.execute(year)
    signups = PersonSlot.joins(slot: :position).where(slot: { active: true, begins_year: year })
    # A training session is no shift, wherever it is held. Left out by position id,
    # since a position's type can be blank.
    on_playa = signups.where(slot: { venue: ON_PLAYA_VENUES, ends_time: Current.time.to_i.. })
                      .where.not(slot: { position_id: Position.by_type(Position::TYPE_TRAINING) })
    in_person = signups.where(slot: { position_id: IN_PERSON_POSITION_IDS })

    people = Person.where(id: on_playa.select(:person_id))
                   .where.not(id: in_person.select(:person_id))
                   .where.not(status: Person::NO_MAILBOX_STATUSES)
                   .order(:callsign)

    # A session deactivated after it ran takes its sign-ups with it, not its passes.
    passed = Training.did_ids_pass_for_year(people.map(&:id), Position::TRAINING, year)
    people = people.reject { |person| passed.key?(person.id) }

    # Nobody left has an In-Person sign-up, so any training they hold is an ART.
    art_ids = signups.where(person_id: people.map(&:id), position: { type: Position::TYPE_TRAINING }).pluck(:person_id)
    people.map { |person| Row.new(person:, art: art_ids.include?(person.id)) }
  end
end
