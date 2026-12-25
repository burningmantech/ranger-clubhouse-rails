# frozen_string_literal: true

# Moves vehicle authorizations out of boolean flags on person_event and live
# team/position/signup lookups into person_authorization, replaying action_logs
# for who, when, and past years (2024 to Current.year).
#
# The three old columns on person_event stay until Release 2
# (DropVehicleAuthorizationFlags) so the previous release can keep serving
# while this rolls out.
class CreatePersonAuthorization < ActiveRecord::Migration[8.1]
  BATCH_SIZE = 1_000
  NO_ENTITY = 0
  FIRST_THRU_YEAR = 2024

  PERSONAL_VEHICLE = "personal-vehicle"
  ORG_VEHICLE_INSURANCE = "org-vehicle-insurance"
  MVR_ELIGIBLE = "mvr-eligible"

  MANUAL = "manual"
  THRU_SIGNUP = "thru-signup"
  THRU_POSITION = "thru-position"
  THRU_TEAM = "thru-team"

  MANUAL_FLAGS = {
    PERSONAL_VEHICLE => "may_request_stickers",
    ORG_VEHICLE_INSURANCE => "org_vehicle_insurance",
    MVR_ELIGIBLE => "mvr_eligible"
  }.freeze

  TEAM_COLUMNS = %w[active mvr_eligible pvr_eligible].freeze
  POSITION_COLUMNS = %w[active mvr_eligible pvr_eligible mvr_signup_eligible].freeze

  ELIGIBLE_CHECKBOX_TYPES = [
    ["mvr_eligible", MVR_ELIGIBLE],
    ["pvr_eligible", PERSONAL_VEHICLE]
  ].freeze

  # First year each eligible checkbox existed, so a missing log up to a past
  # cutoff never backfills a row into a year before the checkbox existed.
  CHECKBOX_FIRST_YEAR = {
    "mvr_eligible" => 2024,
    "pvr_eligible" => 2024,
    "mvr_signup_eligible" => 2025
  }.freeze

  class MigrationPerson < ActiveRecord::Base
    self.table_name = "person"
    self.inheritance_column = nil
  end

  class MigrationPersonEvent < ActiveRecord::Base
    self.table_name = "person_event"
    self.primary_key = [:person_id, :year]
  end

  class MigrationPersonAuthorization < ActiveRecord::Base
    self.table_name = "person_authorization"
  end

  class MigrationActionLog < ActiveRecord::Base
    self.table_name = "action_logs"
  end

  class MigrationTeam < ActiveRecord::Base
    self.table_name = "team"
    self.inheritance_column = nil
  end

  class MigrationPosition < ActiveRecord::Base
    self.table_name = "position"
    self.inheritance_column = nil
  end

  class MigrationSlot < ActiveRecord::Base
    self.table_name = "slot"
  end

  class MigrationPersonTeam < ActiveRecord::Base
    self.table_name = "person_team"
  end

  class MigrationPersonPosition < ActiveRecord::Base
    self.table_name = "person_position"
    self.primary_key = [:person_id, :position_id]
  end

  class MigrationPersonSlot < ActiveRecord::Base
    self.table_name = "person_slot"
    belongs_to :slot, class_name: "CreatePersonAuthorization::MigrationSlot"
  end

  # DDL commits at once on MariaDB, so a run that stopped part way leaves the
  # table behind; guard creation and let the unique index make repeats harmless.
  def up
    unless table_exists?(:person_authorization)
      create_table :person_authorization do |t|
        t.bigint :person_id, null: false
        t.integer :year, null: false
        t.string :authorization_type, null: false
        t.string :authorized_thru, null: false
        t.bigint :entity_id, null: false, default: NO_ENTITY
        t.bigint :authorized_by_id
        t.datetime :authorized_at
        t.index [:person_id, :year, :authorization_type, :authorized_thru, :entity_id],
                unique: true, name: "idx_person_authorization_unique"
        t.index [:year, :authorization_type]
      end
    end
    add_foreign_key :person_authorization, :person unless foreign_key_exists?(:person_authorization, :person)
    MigrationPersonAuthorization.reset_column_information

    convert_authorizations
  end

  def down
    return unless table_exists?(:person_authorization)

    MigrationPersonAuthorization.transaction { restore_flags }
    drop_table :person_authorization
  end

  private

  def convert_authorizations
    people = existing_person_ids
    convert_manual_authorizations(people)
    convert_thru_authorizations(people)
  end

  def convert_manual_authorizations(people)
    timelines = build_flag_timelines
    timelines_by_type = Hash.new { |h, k| h[k] = {} }
    timelines.each do |(person_id, type, year), entry|
      next unless people.include?(person_id)

      timelines_by_type[type][[person_id, year]] = entry
    end

    before_counts = MigrationPersonAuthorization.where(authorized_thru: MANUAL)
                                                .group(:year, :authorization_type)
                                                .count
    without_log = Hash.new(0)
    logged_without_flag = Hash.new(0)
    year_types = Set.new
    rows = []

    MANUAL_FLAGS.each_key do |type|
      flagged = flagged_keys_for(type, people)
      logged = timelines_by_type[type]

      flagged.each do |person_id, year|
        year_types << [year, type]
        entry = logged[[person_id, year]]
        if entry
          rows << {
            person_id:,
            year:,
            authorization_type: type,
            authorized_thru: MANUAL,
            entity_id: NO_ENTITY,
            authorized_at: entry[:authorized_at],
            authorized_by_id: entry[:authorized_by_id]
          }
        else
          without_log[[year, type]] += 1
          rows << {
            person_id:,
            year:,
            authorization_type: type,
            authorized_thru: MANUAL,
            entity_id: NO_ENTITY,
            authorized_at: nil,
            authorized_by_id: nil
          }
        end
      end

      logged.each_key do |person_id, year|
        next if flagged.include?([person_id, year])

        year_types << [year, type]
        logged_without_flag[[year, type]] += 1
      end
    end

    insert_authorizations(rows)
    after_counts = MigrationPersonAuthorization.where(authorized_thru: MANUAL)
                                               .group(:year, :authorization_type)
                                               .count

    year_types.sort.each do |year, type|
      written = after_counts.fetch([year, type], 0) - before_counts.fetch([year, type], 0)
      say "#{year} #{type} (#{MANUAL}): #{written} rows written, " \
          "#{without_log[[year, type]]} without log, " \
          "#{logged_without_flag[[year, type]]} logged with flag off", true
    end
  end

  # Builds the open authorization timeline per [person_id, type, year] across
  # person-event-create and person-event-update in action_logs.id order.
  # Returns only entries whose timeline ends on true.
  #
  # Kept reusable for Release 2 (DropVehicleAuthorizationFlags).
  def build_flag_timelines
    transitions = []

    collect_event_transitions("person-event-create", MANUAL_FLAGS.values, transitions) do |log, data|
      extract_person_event_transitions(log, data, update: false)
    end
    collect_event_transitions("person-event-update", MANUAL_FLAGS.values, transitions) do |log, data|
      extract_person_event_transitions(log, data, update: true)
    end

    transitions.sort_by!(&:first)

    timelines = {}
    transitions.each do |_id, person_id, type, year, enabled, actor_id, authorized_at|
      key = [person_id, type, year]
      if enabled
        timelines[key] ||= { authorized_at:, authorized_by_id: actor_id }
      else
        timelines.delete(key)
      end
    end
    timelines
  end

  def collect_event_transitions(event, keys, transitions)
    each_event_log(event, keys) do |log, data|
      extracted = yield(log, data)
      transitions.concat(extracted) if extracted
    end
  end

  def each_event_log(event, keys = nil)
    scope = MigrationActionLog.where(event:)
    scope = scope.where(data_mentions(keys)) if keys
    scope.select(:id, :person_id, :target_person_id, :created_at, :data)
         .find_each(batch_size: BATCH_SIZE) do |log|
      data = parse_json_object(log.data)
      next unless data

      yield(log, data)
    end
  end

  def extract_person_event_transitions(log, data, update:)
    composite = data["person_id:year"]
    if composite.is_a?(Hash)
      subject_id = parse_id(composite["person_id"])
      year = parse_id(composite["year"])
    end
    subject_id ||= parse_id(data["person_id"]) || log.target_person_id
    year ||= parse_id(data["year"])
    return unless subject_id&.positive? && year&.positive?

    results = []
    MANUAL_FLAGS.each do |type, column|
      next unless data.key?(column)

      enabled = update ? parse_update_flag(data[column]) : parse_flag(data[column])
      results << [log.id, subject_id, type, year, enabled, log.person_id, log.created_at] unless enabled.nil?
    end
    results
  end

  def convert_thru_authorizations(people)
    current_year = ::Current.year
    return if current_year < FIRST_THRU_YEAR

    live_teams = load_live_teams
    live_positions = load_live_positions
    live_team_members = load_live_memberships(MigrationPersonTeam, :team_id, people)
    live_position_grants = load_live_memberships(MigrationPersonPosition, :position_id, people)

    team_checkbox_logs = load_checkbox_logs("team-create", "team-update", TEAM_COLUMNS)
    position_checkbox_logs = load_checkbox_logs("position-create", "position-update", POSITION_COLUMNS)
    team_membership_logs = load_team_membership_logs(people)
    position_grant_logs = load_position_grant_logs(people)

    all_team_ids = (live_teams.keys | team_checkbox_logs.keys.map(&:first) | team_membership_logs.keys)
    all_position_ids = (live_positions.keys | position_checkbox_logs.keys.map(&:first) | position_grant_logs.keys)

    rows = []
    signup_eligible_positions_by_year = {}

    (FIRST_THRU_YEAR..current_year).each do |year|
      is_current = (year == current_year)
      cutoff = Time.local(year, 12, 31, 23, 59, 59, 999_999)

      rows.concat(
        build_membership_rows(
          year:, cutoff:, is_current:, source: THRU_TEAM,
          entity_ids: all_team_ids, live_entities: live_teams,
          checkbox_logs: team_checkbox_logs,
          live_memberships: live_team_members, membership_logs: team_membership_logs
        )
      )
      rows.concat(
        build_membership_rows(
          year:, cutoff:, is_current:, source: THRU_POSITION,
          entity_ids: all_position_ids, live_entities: live_positions,
          checkbox_logs: position_checkbox_logs,
          live_memberships: live_position_grants, membership_logs: position_grant_logs
        )
      )

      signup_eligible_positions_by_year[year] = signup_eligible_positions(
        all_position_ids, live_positions, position_checkbox_logs, year, cutoff, is_current
      )
    end

    rows.concat(build_signup_rows(people, current_year, signup_eligible_positions_by_year))

    before_counts = MigrationPersonAuthorization.where.not(authorized_thru: MANUAL)
                                                .group(:year, :authorization_type, :authorized_thru)
                                                .count
    insert_authorizations(rows)
    after_counts = MigrationPersonAuthorization.where.not(authorized_thru: MANUAL)
                                               .group(:year, :authorization_type, :authorized_thru)
                                               .count

    keys = rows.map { |row| [row[:year], row[:authorization_type], row[:authorized_thru]] }.uniq.sort
    keys.each do |year, type, source|
      written = after_counts.fetch([year, type, source], 0) - before_counts.fetch([year, type, source], 0)
      say "#{year} #{type} (#{source}): #{written} rows written", true
    end
  end

  def load_live_teams
    MigrationTeam.pluck(:id, :active, :mvr_eligible, :pvr_eligible)
                 .each_with_object({}) do |(id, active, mvr_eligible, pvr_eligible), hash|
      hash[id] = { "active" => active, "mvr_eligible" => mvr_eligible, "pvr_eligible" => pvr_eligible }
    end
  end

  def load_live_positions
    MigrationPosition.pluck(:id, :active, :mvr_eligible, :pvr_eligible, :mvr_signup_eligible)
                     .each_with_object({}) do |(id, active, mvr_eligible, pvr_eligible, mvr_signup_eligible), hash|
      hash[id] = {
        "active" => active,
        "mvr_eligible" => mvr_eligible,
        "pvr_eligible" => pvr_eligible,
        "mvr_signup_eligible" => mvr_signup_eligible
      }
    end
  end

  def load_live_memberships(model, entity_column, people)
    memberships = Hash.new { |h, k| h[k] = Set.new }
    model.pluck(:person_id, entity_column).each do |person_id, entity_id|
      memberships[entity_id] << person_id if people.include?(person_id)
    end
    memberships
  end

  def load_checkbox_logs(create_event, update_event, columns)
    logs = Hash.new { |h, k| h[k] = [] }

    each_event_log(create_event, columns) do |log, data|
      record_checkbox_events(logs, log, data, columns, update: false)
    end
    each_event_log(update_event, columns) do |log, data|
      record_checkbox_events(logs, log, data, columns, update: true)
    end

    logs.each_value { |events| events.sort_by! { |ev| [ev[:created_at], ev[:id]] } }
    logs.default_proc = nil
    logs
  end

  def record_checkbox_events(logs, log, data, columns, update:)
    entity_id = parse_id(data["id"])
    return unless entity_id&.positive? && log.created_at

    columns.each do |col|
      next unless data.key?(col)

      raw = data[col]
      if update
        old_val, new_val = parse_update_pair(raw)
        next if new_val.nil?
      else
        # Clubhouse 3 logs create changes as [old, new] pairs; Clubhouse 2 logged flat values.
        new_val = parse_update_flag(raw)
        next if new_val.nil?

        old_val = false
      end

      logs[[entity_id, col]] << {
        id: log.id,
        created_at: log.created_at,
        actor_id: log.person_id,
        old_val:,
        new_val:
      }
    end
  end

  def load_team_membership_logs(people)
    logs = Hash.new { |h, k| h[k] = Hash.new { |inner, key| inner[key] = [] } }

    [["person-team-add", true], ["person-team-remove", false]].each do |event, added|
      each_event_log(event) do |log, data|
        subject_id = log.target_person_id
        next unless subject_id && people.include?(subject_id) && log.created_at

        team_id = parse_id(data["team_id"])
        next unless team_id&.positive?

        logs[team_id][subject_id] << {
          id: log.id,
          created_at: log.created_at,
          actor_id: log.person_id,
          added:
        }
      end
    end

    sort_membership_logs(logs)
  end

  def load_position_grant_logs(people)
    logs = Hash.new { |h, k| h[k] = Hash.new { |inner, key| inner[key] = [] } }

    [["person-position-add", true], ["person-position-remove", false]].each do |event, added|
      each_event_log(event) do |log, data|
        subject_id = log.target_person_id
        next unless subject_id && people.include?(subject_id) && log.created_at

        raw_ids = []
        raw_ids.concat(data["position_ids"]) if data["position_ids"].is_a?(Array)
        raw_ids << data["position_id"] if data.key?("position_id")

        raw_ids.filter_map { |raw| parse_id(raw) }.select(&:positive?).uniq.each do |position_id|
          logs[position_id][subject_id] << {
            id: log.id,
            created_at: log.created_at,
            actor_id: log.person_id,
            added:
          }
        end
      end
    end

    sort_membership_logs(logs)
  end

  def sort_membership_logs(logs)
    logs.each_value do |by_person|
      by_person.each_value { |events| events.sort_by! { |ev| [ev[:created_at], ev[:id]] } }
      by_person.default_proc = nil
    end
    logs.default_proc = nil
    logs
  end

  def build_membership_rows(year:, cutoff:, is_current:, source:, entity_ids:, live_entities:,
                            checkbox_logs:, live_memberships:, membership_logs:)
    rows = []

    entity_ids.each do |entity_id|
      live_entity = live_entities[entity_id]
      active, = checkbox_state_at(checkbox_logs, live_entity, entity_id, "active", year, cutoff, is_current)
      next unless active

      eligible_types = ELIGIBLE_CHECKBOX_TYPES.filter_map do |col, type|
        eligible, turned_on = checkbox_state_at(checkbox_logs, live_entity, entity_id, col, year, cutoff, is_current)
        [type, turned_on] if eligible
      end
      next if eligible_types.empty?

      live_people = live_memberships[entity_id]
      logged_people = membership_logs[entity_id] || {}
      candidate_people = is_current ? live_people : (live_people | logged_people.keys)

      candidate_people.each do |person_id|
        events = logged_people[person_id] || []
        held, joined = membership_state_at(events, live_people.include?(person_id), cutoff, is_current)
        next unless held

        eligible_types.each do |type, turned_on|
          authorized_at, authorized_by_id = latest_authorization(year, joined, turned_on)
          rows << {
            person_id:,
            year:,
            authorization_type: type,
            authorized_thru: source,
            entity_id:,
            authorized_at:,
            authorized_by_id:
          }
        end
      end
    end

    rows
  end

  def signup_eligible_positions(position_ids, live_positions, checkbox_logs, year, cutoff, is_current)
    eligible = Set.new
    position_ids.each do |position_id|
      live_entity = live_positions[position_id]
      active, = checkbox_state_at(checkbox_logs, live_entity, position_id, "active", year, cutoff, is_current)
      next unless active

      signup_eligible, = checkbox_state_at(
        checkbox_logs, live_entity, position_id, "mvr_signup_eligible", year, cutoff, is_current
      )
      eligible << position_id if signup_eligible
    end
    eligible
  end

  def build_signup_rows(people, current_year, eligible_positions_by_year)
    slot_table = MigrationSlot.arel_table
    signups = MigrationPersonSlot.joins(:slot)
                                 .where(slot: { active: true, begins_year: FIRST_THRU_YEAR..current_year })
                                 .pluck(:person_id, :slot_id, :created_at,
                                        slot_table[:begins_year], slot_table[:position_id])

    qualifying = signups.select do |person_id, _slot_id, _created_at, year, position_id|
      people.include?(person_id) && eligible_positions_by_year[year]&.include?(position_id)
    end
    return [] if qualifying.empty?

    actors = load_slot_add_actors(qualifying)

    qualifying.map do |person_id, slot_id, created_at, year, _position_id|
      {
        person_id:,
        year:,
        authorization_type: MVR_ELIGIBLE,
        authorized_thru: THRU_SIGNUP,
        entity_id: slot_id,
        authorized_at: created_at,
        authorized_by_id: actors[[person_id, slot_id]]
      }
    end
  end

  def load_slot_add_actors(qualifying)
    slots_by_person = Hash.new { |h, k| h[k] = Set.new }
    qualifying.each { |person_id, slot_id, *| slots_by_person[person_id] << slot_id }

    best = {}
    slots_by_person.keys.each_slice(500) do |person_batch|
      MigrationActionLog.where(event: "person-slot-add", target_person_id: person_batch)
                        .select(:id, :person_id, :target_person_id, :created_at, :data)
                        .find_each(batch_size: BATCH_SIZE) do |log|
        data = parse_json_object(log.data)
        next unless data

        slot_id = parse_id(data["slot_id"])
        next unless slot_id && slots_by_person[log.target_person_id].include?(slot_id)

        pair = [log.target_person_id, slot_id]
        order_key = [log.created_at || Time.at(0), log.id]
        if !best[pair] || (order_key <=> best[pair][:order_key]) > 0
          best[pair] = { order_key:, actor_id: log.person_id }
        end
      end
    end

    best.transform_values { |entry| entry[:actor_id] }
  end

  def checkbox_state_at(checkbox_logs, live_entity, entity_id, col, year, cutoff, is_current)
    events = checkbox_logs[[entity_id, col]] || []
    turned_on = nil
    last_before = nil
    first_after = nil

    events.each do |ev|
      if ev[:created_at] <= cutoff
        last_before = ev
        if ev[:new_val]
          turned_on ||= { at: ev[:created_at], by: ev[:actor_id], id: ev[:id] }
        else
          turned_on = nil
        end
      else
        first_after ||= ev
        break
      end
    end

    if is_current
      is_on = live_entity ? !!live_entity[col] : false
      return [is_on, is_on ? turned_on : nil]
    end

    is_on = if last_before
              last_before[:new_val]
            elsif (min_year = CHECKBOX_FIRST_YEAR[col]) && year < min_year
              false
            elsif first_after
              first_after[:old_val]
            else
              live_entity.nil? ? (col == "active") : !!live_entity[col]
            end

    [is_on, is_on ? turned_on : nil]
  end

  def membership_state_at(events, in_live_table, cutoff, is_current)
    joined = nil
    last_before = nil
    first_after = nil

    events.each do |ev|
      if ev[:created_at] <= cutoff
        last_before = ev
        if ev[:added]
          joined ||= { at: ev[:created_at], by: ev[:actor_id], id: ev[:id] }
        else
          joined = nil
        end
      else
        first_after ||= ev
        break
      end
    end

    return [in_live_table, in_live_table ? joined : nil] if is_current

    held = if last_before
             last_before[:added]
           elsif first_after
             !first_after[:added]
           else
             in_live_table
           end

    [held, held ? joined : nil]
  end

  def latest_authorization(year, joined, turned_on)
    best_at = Time.local(year, 1, 1, 0, 0, 0)
    best_by = nil
    best_id = -1

    [joined, turned_on].each do |event|
      next unless event
      next unless event[:at] > best_at || (event[:at] == best_at && event[:id] > best_id)

      best_at = event[:at]
      best_by = event[:by]
      best_id = event[:id]
    end

    [best_at, best_by]
  end

  def existing_person_ids
    MigrationPerson.pluck(:id).to_set
  end

  def flagged_keys_for(type, existing_people)
    column = MANUAL_FLAGS.fetch(type)
    MigrationPersonEvent.where(column => true).pluck(:person_id, :year)
                        .select { |person_id, _year| existing_people.include?(person_id) }
                        .to_set
  end

  def insert_authorizations(rows)
    rows.each_slice(BATCH_SIZE) do |batch|
      MigrationPersonAuthorization.insert_all(batch)
    end
  end

  # Copies manual rows back into the old flags and clears any flag with no
  # manual row. Uses update_all so timestamps are not touched.
  def restore_flags
    pairs = MigrationPersonAuthorization.where(authorization_type: MANUAL_FLAGS.keys, authorized_thru: MANUAL)
                                        .distinct
                                        .pluck(:person_id, :year)
    pairs.each_slice(BATCH_SIZE) do |batch|
      MigrationPersonEvent.insert_all(batch.map { |person_id, year| { person_id:, year: } })
    end

    MANUAL_FLAGS.each do |type, column|
      authorized = MigrationPersonAuthorization.where(authorization_type: type, authorized_thru: MANUAL)
                                               .distinct
                                               .pluck(:person_id, :year)
                                               .to_set
      flagged = MigrationPersonEvent.where(column => true).pluck(:person_id, :year).to_set

      (authorized - flagged).to_a.each_slice(BATCH_SIZE) do |batch|
        MigrationPersonEvent.where([:person_id, :year] => batch).update_all(column => true)
      end
      (flagged - authorized).to_a.each_slice(BATCH_SIZE) do |batch|
        MigrationPersonEvent.where([:person_id, :year] => batch).update_all(column => false)
      end
    end
  end

  def data_mentions(keys)
    column = MigrationActionLog.arel_table[:data]
    keys.map { |key| column.matches("%\"#{MigrationActionLog.sanitize_sql_like(key)}\"%") }.reduce(:or)
  end

  def parse_json_object(raw)
    return nil unless raw.is_a?(String) && !raw.empty?

    parsed = JSON.parse(raw)
    parsed if parsed.is_a?(Hash)
  rescue JSON::ParserError
    nil
  end

  def parse_id(value)
    return value if value.is_a?(Integer)
    return nil unless value.is_a?(String)

    Integer(value, 10, exception: false)
  end

  def parse_flag(value)
    case value
    when true, 1, "1", "true" then true
    when false, 0, "0", "false" then false
    end
  end

  def parse_update_flag(value)
    return parse_flag(value[1]) if value.is_a?(Array) && value.size == 2

    parse_flag(value)
  end

  def parse_update_pair(value)
    if value.is_a?(Array) && value.size == 2
      new_val = parse_flag(value[1])
      return [nil, nil] if new_val.nil?

      old_val = parse_flag(value[0])
      old_val = !new_val if old_val.nil?
      return [old_val, new_val]
    end

    new_val = parse_flag(value)
    return [nil, nil] if new_val.nil?

    [!new_val, new_val]
  end
end
