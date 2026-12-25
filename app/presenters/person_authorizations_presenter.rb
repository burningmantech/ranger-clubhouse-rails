# frozen_string_literal: true

# Builds the display rows for Person › Vehicles' authorizations table, loading
# team, position, and slot titles in one query per table.
class PersonAuthorizationsPresenter
  TYPES = [
    [PersonAuthorization::ORG_VEHICLE_INSURANCE, "Motor Vehicle Record Approved"],
    [PersonAuthorization::MVR_ELIGIBLE, "May Submit a Motor Vehicle Record Request"],
    [PersonAuthorization::PERSONAL_VEHICLE, "May Submit a Personal Vehicle Request"]
  ].freeze

  SOURCE_ORDER = {
    PersonAuthorization::MANUAL => 0,
    PersonAuthorization::AUTOMATIC => 1,
    PersonAuthorization::THRU_TEAM => 2,
    PersonAuthorization::THRU_POSITION => 3,
    PersonAuthorization::THRU_SIGNUP => 4
  }.freeze

  Row = Struct.new(:authorization_type, :label, :record, :source_title, :slot, :other_rows, keyword_init: true) do
    def authorized? = !record.nil?

    def manual? = record&.authorized_thru == PersonAuthorization::MANUAL
  end

  def self.rows_for(person_id, year)
    new(person_id, year).rows
  end

  def initialize(person_id, year)
    @person_id = person_id
    @year = year
  end

  def rows
    records = PersonAuthorization.where(person_id: @person_id, year: @year).includes(:authorized_by).to_a
    titles = load_source_titles(records)
    by_type = records.group_by(&:authorization_type)

    TYPES.flat_map do |type, label|
      type_records = by_type[type]
      if type_records.blank?
        [Row.new(authorization_type: type, label:, record: nil, source_title: nil, slot: nil, other_rows: [])]
      else
        built = type_records.map { |record| build_row(type, label, record, titles) }
                            .sort_by { |row| sort_key(row) }
        built.each { |row| row.other_rows = built.reject { |other| other.equal?(row) } }
        built
      end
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

  def build_row(type, label, record, titles)
    slot = nil
    source_title =
      case record.authorized_thru
      when PersonAuthorization::THRU_TEAM
        titles[:teams][record.entity_id]
      when PersonAuthorization::THRU_POSITION
        titles[:positions][record.entity_id]
      when PersonAuthorization::THRU_SIGNUP
        slot = titles[:slots][record.entity_id]
        titles[:positions][slot.position_id] if slot
      end

    Row.new(authorization_type: type, label:, record:, source_title:, slot:, other_rows: [])
  end

  def sort_key(row)
    record = row.record
    [
      SOURCE_ORDER.fetch(record.authorized_thru, 99),
      sort_title(row).downcase,
      row.slot&.begins || Time.at(0),
      record.entity_id
    ]
  end

  def sort_title(row)
    record = row.record
    case record.authorized_thru
    when PersonAuthorization::THRU_TEAM
      row.source_title || "Team ##{record.entity_id}"
    when PersonAuthorization::THRU_POSITION
      row.source_title || "Position ##{record.entity_id}"
    when PersonAuthorization::THRU_SIGNUP
      row.slot ? (row.source_title || "Position ##{row.slot.position_id}") : "Sign-up ##{record.entity_id}"
    else
      ""
    end
  end
end
