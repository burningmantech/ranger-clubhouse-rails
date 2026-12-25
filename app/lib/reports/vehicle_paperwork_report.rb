# frozen_string_literal: true

# Builds the /vehicles/paperwork roster for an event year from
# person_authorization and person_agreement.
#
# Lists everyone who holds a vehicle authorization or has signed the Vehicle Use
# Protocol for the year, with their Personal Vehicle Agreement status and the
# sources of each authorization.
class VehiclePaperworkReport
  ALL = UiComponents::FilterBarHelper::ALL_FILTER

  APPROVED = "approved"
  NOT_APPROVED = "not_approved"
  ELIGIBLE = "eligible"
  NOT_ELIGIBLE = "not_eligible"

  # Every filter the page offers, in the order the panel shows them. The four
  # yes/no filters read a predicate off the row; the four list filters ask
  # whether a title is in one of the row's collections.
  FLAG_FILTERS = { mvr_approval: :record_approved,
                   mvr_eligible: :mvr_eligible?,
                   pvr_approval: :pvr_approved,
                   pvr_eligible: :pvr_eligible? }.freeze

  LIST_FILTERS = { mvr_team: :mvr_teams,
                   mvr_position: :mvr_positions,
                   pvr_team: :pvr_teams,
                   pvr_position: :pvr_positions }.freeze

  FILTER_KEYS = (FLAG_FILTERS.keys + LIST_FILTERS.keys + [:callsign]).freeze

  Signup = Struct.new(:position_title, :begins, :timezone, keyword_init: true)

  Row = Struct.new(:person, :signed_vup, :record_approved, :pvr_approved,
                   :mvr_manual, :pvr_manual,
                   :mvr_teams, :mvr_positions, :mvr_signups,
                   :pvr_teams, :pvr_positions, keyword_init: true) do
    def callsign = person.callsign

    def status = person.status

    def sort_key = person.callsign.to_s.downcase

    def mvr_eligible? = mvr_manual || mvr_teams.any? || mvr_positions.any? || mvr_signups.any?

    def pvr_eligible? = pvr_manual || pvr_teams.any? || pvr_positions.any?
  end

  # #rows is what the filters left; the counts and *_options always describe the
  # whole year so stat boxes and pickers do not collapse when filters are applied.
  Result = Struct.new(:rows, :total_count, :vup_count, :record_approved_count,
                      :pvr_approved_count, :mvr_eligible_count, :pvr_eligible_count,
                      :mvr_team_options, :mvr_position_options,
                      :pvr_team_options, :pvr_position_options,
                      keyword_init: true) do
    def any? = rows.any?

    def empty_year? = total_count.zero?
  end

  class << self
    # year:    event year to report on
    # filters: any of FILTER_KEYS; blank or "all" means no narrowing
    def for_year(year, filters = {})
      rows = build_rows(year).sort_by(&:sort_key)

      Result.new(rows: filter(rows, filters),
                 total_count: rows.size,
                 vup_count: rows.count(&:signed_vup),
                 record_approved_count: rows.count(&:record_approved),
                 pvr_approved_count: rows.count(&:pvr_approved),
                 mvr_eligible_count: rows.count(&:mvr_eligible?),
                 pvr_eligible_count: rows.count(&:pvr_eligible?),
                 mvr_team_options: titles_in(rows, :mvr_teams),
                 mvr_position_options: titles_in(rows, :mvr_positions),
                 pvr_team_options: titles_in(rows, :pvr_teams),
                 pvr_position_options: titles_in(rows, :pvr_positions))
    end

    private

    # Every team or position title actually present on somebody in the roster,
    # so the picker never offers a choice that would empty the table.
    def titles_in(rows, collection)
      rows.flat_map { |row| row.public_send(collection) }.uniq.sort_by(&:downcase)
    end

    def build_rows(year)
      authorizations = PersonAuthorization.where(year:)
                                          .pluck(:person_id, :authorization_type, :authorized_thru, :entity_id)
      by_person = collect_authorizations(authorizations)
      motorpool_ids = PersonAgreement.where(agreement_tag: Document::MOTORPOOL_POLICY_TAG, year:)
                                     .pluck(:person_id).to_set

      ids = (by_person.keys | motorpool_ids.to_a)
      return [] if ids.empty?

      pvr_signed_ids = PersonAgreement.signed_person_ids(Document::PERSONAL_VEHICLE_AGREEMENT_TAG, year, ids)

      people(ids).map do |person|
        entry = by_person[person.id]

        Row.new(person:,
                signed_vup: motorpool_ids.include?(person.id),
                record_approved: entry ? entry[:record_approved] : false,
                pvr_approved: pvr_signed_ids.include?(person.id),
                mvr_manual: entry ? entry[:mvr_manual] : false,
                pvr_manual: entry ? entry[:pvr_manual] : false,
                mvr_teams: entry ? entry[:mvr_teams].sort_by(&:downcase) : [],
                mvr_positions: entry ? entry[:mvr_positions].sort_by(&:downcase) : [],
                mvr_signups: entry ? sort_signups(entry[:mvr_signups]) : [],
                pvr_teams: entry ? entry[:pvr_teams].sort_by(&:downcase) : [],
                pvr_positions: entry ? entry[:pvr_positions].sort_by(&:downcase) : [])
      end
    end

    def collect_authorizations(authorizations)
      return {} if authorizations.empty?

      titles = load_source_titles(authorizations)
      by_person = {}

      authorizations.each do |person_id, type, thru, entity_id|
        entry = (by_person[person_id] ||= new_person_entry)
        record_authorization_entry(entry, type, thru, entity_id, titles)
      end

      by_person
    end

    def load_source_titles(authorizations)
      team_ids = authorizations.filter_map { |_, _, thru, id| id if thru == PersonAuthorization::THRU_TEAM }.uniq
      slot_ids = authorizations.filter_map { |_, _, thru, id| id if thru == PersonAuthorization::THRU_SIGNUP }.uniq
      position_ids = authorizations.filter_map { |_, _, thru, id| id if thru == PersonAuthorization::THRU_POSITION }.uniq

      teams = team_ids.any? ? Team.where(id: team_ids).pluck(:id, :title).to_h : {}
      slots = slot_ids.any? ? Slot.where(id: slot_ids).select(:id, :position_id, :begins, :timezone).index_by(&:id) : {}
      all_position_ids = (position_ids + slots.values.map(&:position_id)).compact.uniq
      positions = all_position_ids.any? ? Position.where(id: all_position_ids).pluck(:id, :title).to_h : {}

      { teams:, slots:, positions: }
    end

    def new_person_entry
      {
        record_approved: false,
        mvr_manual: false,
        pvr_manual: false,
        mvr_teams: [],
        mvr_positions: [],
        mvr_signups: [],
        pvr_teams: [],
        pvr_positions: []
      }
    end

    def record_authorization_entry(entry, type, thru, entity_id, titles)
      case type
      when PersonAuthorization::ORG_VEHICLE_INSURANCE
        entry[:record_approved] = true
      when PersonAuthorization::MVR_ELIGIBLE
        record_mvr_source(entry, thru, entity_id, titles)
      when PersonAuthorization::PERSONAL_VEHICLE
        record_pvr_source(entry, thru, entity_id, titles)
      end
    end

    def record_mvr_source(entry, thru, entity_id, titles)
      case thru
      when PersonAuthorization::MANUAL
        entry[:mvr_manual] = true
      when PersonAuthorization::THRU_TEAM
        entry[:mvr_teams] << (titles[:teams][entity_id] || "Team ##{entity_id}")
      when PersonAuthorization::THRU_POSITION
        entry[:mvr_positions] << (titles[:positions][entity_id] || "Position ##{entity_id}")
      when PersonAuthorization::THRU_SIGNUP
        entry[:mvr_signups] << build_signup(entity_id, titles)
      end
    end

    def record_pvr_source(entry, thru, entity_id, titles)
      case thru
      when PersonAuthorization::MANUAL
        entry[:pvr_manual] = true
      when PersonAuthorization::THRU_TEAM
        entry[:pvr_teams] << (titles[:teams][entity_id] || "Team ##{entity_id}")
      when PersonAuthorization::THRU_POSITION
        entry[:pvr_positions] << (titles[:positions][entity_id] || "Position ##{entity_id}")
      end
    end

    def build_signup(slot_id, titles)
      slot = titles[:slots][slot_id]
      return Signup.new(position_title: "Sign-up ##{slot_id}", begins: nil, timezone: nil) unless slot

      title = titles[:positions][slot.position_id] || "Position ##{slot.position_id}"
      Signup.new(position_title: title, begins: slot.begins, timezone: slot.timezone)
    end

    def sort_signups(signups)
      signups.sort_by { |s| [s.begins ? 0 : 1, s.begins || Time.at(0), s.position_title.downcase] }
    end

    # Only the three columns the roster shows. Full Person records so the table
    # can hand them to callsign_link.
    def people(ids)
      Person.where(id: ids).select(:id, :callsign, :status)
    end

    def filter(rows, filters)
      rows = filter_flags(rows, filters)
      rows = filter_lists(rows, filters)
      filter_callsign(rows, filters[:callsign])
    end

    # "approved"/"eligible" keep the rows the predicate is true for;
    # "not_approved"/"not_eligible" keep the rest.
    def filter_flags(rows, filters)
      FLAG_FILTERS.reduce(rows) do |kept, (key, predicate)|
        value = filters[key]
        next kept unless active?(value)

        wanted = [APPROVED, ELIGIBLE].include?(value)
        kept.select { |row| row.public_send(predicate) == wanted }
      end
    end

    def filter_lists(rows, filters)
      LIST_FILTERS.reduce(rows) do |kept, (key, collection)|
        title = filters[key]
        next kept unless active?(title)

        kept.select { |row| row.public_send(collection).include?(title) }
      end
    end

    def filter_callsign(rows, callsign)
      return rows if callsign.blank?

      needle = callsign.downcase
      rows.select { |row| row.callsign.to_s.downcase.include?(needle) }
    end

    # The "all" sentinel is present?, so compact_blank does not drop it;
    # comparing it straight against a value would match nothing and silently
    # empty the table.
    def active?(value) = value.present? && value != ALL
  end
end
