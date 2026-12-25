# frozen_string_literal: true

# Builds the display cards for Person › Vehicles' authorizations sections,
# loading team, position, slot, and held sign-up position titles in one query
# per table.
class PersonAuthorizationsPresenter
  TYPES = [
    [PersonAuthorization::ORG_VEHICLE_INSURANCE, "Motor Vehicle Record Approved"],
    [PersonAuthorization::MVR_ELIGIBLE, "May Submit a Motor Vehicle Record Request"],
    [PersonAuthorization::PERSONAL_VEHICLE, "May Submit a Personal Vehicle Request"]
  ].freeze

  SignupShift = Data.define(:slot, :record)
  SignupPosition = Data.define(:title, :shifts)

  Card = Struct.new(:type, :label, :manual, :imported, :teams, :positions, :signups, :supports_signups,
                    keyword_init: true) do
    def authorized?
      !manual.nil? || !imported.nil? || teams.any? || positions.any? || signups.any? { |s| s.shifts.any? }
    end

    def other_authorization_names
      names = []
      names << "Automatic import" if imported
      names.concat(teams, positions, signups.filter_map { |s| s.title if s.shifts.any? })
      names.uniq
    end
  end

  def self.cards_for(person_id, year)
    new(person_id, year).cards
  end

  def initialize(person_id, year)
    @person_id = person_id
    @year = year
  end

  def cards
    records = PersonAuthorization.where(person_id: @person_id, year: @year).includes(:authorized_by).to_a
    titles = load_source_titles(records)
    held_signup_positions = load_held_signup_positions
    by_type = records.group_by(&:authorization_type)

    TYPES.map do |type, label|
      build_card(type, label, by_type.fetch(type, []), titles, held_signup_positions)
    end
  end

  private

  def load_source_titles(records)
    team_ids = records.filter_map { |r| r.entity_id if r.authorized_thru == PersonAuthorization::THRU_TEAM }.uniq
    slot_ids = records.filter_map { |r| r.entity_id if r.authorized_thru == PersonAuthorization::THRU_SIGNUP }.uniq
    position_ids = records.filter_map { |r| r.entity_id if r.authorized_thru == PersonAuthorization::THRU_POSITION }.uniq

    teams = team_ids.any? ? Team.where(id: team_ids).pluck(:id, :title).to_h : {}
    slots = slot_ids.any? ? Slot.where(id: slot_ids).select(:id, :position_id, :begins, :timezone).index_by(&:id) : {}
    all_position_ids = (position_ids + slots.values.map(&:position_id)).compact.uniq
    positions = all_position_ids.any? ? Position.where(id: all_position_ids).pluck(:id, :title).to_h : {}

    { teams:, slots:, positions: }
  end

  def load_held_signup_positions
    return {} unless @year == Current.year

    Position.joins(:person_position)
            .where(active: true, mvr_signup_eligible: true, person_position: { person_id: @person_id })
            .pluck(:id, :title)
            .to_h
  end

  def build_card(type, label, type_records, titles, held_signup_positions)
    supports_signups = PersonAuthorization::ALLOWED_SOURCES.fetch(type, []).include?(PersonAuthorization::THRU_SIGNUP)
    manual = type_records.find { |r| r.authorized_thru == PersonAuthorization::MANUAL }
    imported = type_records.find { |r| r.authorized_thru == PersonAuthorization::AUTOMATIC }

    teams = type_records
            .select { |r| r.authorized_thru == PersonAuthorization::THRU_TEAM }
            .map { |r| titles[:teams][r.entity_id] || "Team ##{r.entity_id}" }
            .sort_by(&:downcase)

    positions = type_records
                .select { |r| r.authorized_thru == PersonAuthorization::THRU_POSITION }
                .map { |r| titles[:positions][r.entity_id] || "Position ##{r.entity_id}" }
                .sort_by(&:downcase)

    signups = build_signups(type_records, titles, supports_signups ? held_signup_positions : {})

    Card.new(type:, label:, manual:, imported:, teams:, positions:, signups:, supports_signups:)
  end

  def build_signups(type_records, titles, held_signup_positions)
    grouped = {}

    type_records.each do |record|
      next unless record.authorized_thru == PersonAuthorization::THRU_SIGNUP

      slot = titles[:slots][record.entity_id]
      if slot
        key = [:position, slot.position_id]
        title = titles[:positions][slot.position_id] || "Position ##{slot.position_id}"
      else
        key = [:deleted_slot, record.entity_id]
        title = "Sign-up ##{record.entity_id}"
      end

      grouped[key] ||= { title:, shifts: [] }
      grouped[key][:shifts] << SignupShift.new(slot:, record:)
    end

    held_signup_positions.each do |position_id, title|
      grouped[[:position, position_id]] ||= { title:, shifts: [] }
    end

    grouped.values
           .map do |entry|
             shifts = entry[:shifts].sort_by { |s| [s.slot&.begins || Time.at(0), s.record.entity_id] }
             SignupPosition.new(title: entry[:title], shifts:)
           end
           .sort_by { |s| s.title.downcase }
  end
end
