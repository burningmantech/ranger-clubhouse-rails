# frozen_string_literal: true

module VehicleEligibility
  include BasicCacheHelper

  CACHE_PREFIX = "person-vehicle-"
  BATCH_SIZE = 1_000
  THRU_SOURCES = [
    PersonAuthorization::THRU_TEAM,
    PersonAuthorization::THRU_POSITION,
    PersonAuthorization::THRU_SIGNUP
  ].freeze

  def self.is_person_eligible?(person_id, year, person_event = nil)
    key = cache_key(person_id, year)
    return cache_read(key) if cache_exist?(key)

    person_event ||= PersonEvent.first_or_new_for_person_year(person_id, year)
    eligible = is_mvr_eligible?(person_id, person_event, year) || is_pvr_eligible?(person_id, person_event, year)
    cache_write(key, eligible)
    eligible
  end

  # Eligibility depends on the year (signups, person_event are per-year), so the cache
  # must be keyed per-year too — otherwise one year's result poisons another's.
  def self.cache_key(person_id, year)
    "#{CACHE_PREFIX}#{person_id}-#{year}"
  end

  def self.purge_cache(person_id, year)
    cache_delete(cache_key(person_id, year))
  end

  # Is the person MVR eligible?
  #
  # @param [Integer] person_id
  # @param [PersonEvent, nil] person_event
  # @param [Integer] year
  # @return [Boolean]

  def self.is_mvr_eligible?(person_id, person_event, year)
    return true if person_event&.mvr_eligible

    PersonTeam.have_mvr_eligible_for_person(person_id) || PersonSlot.mvr_eligible_signups?(person_id, year)
  end

  # Is the person Personal Vehicle eligible?
  #
  # @param person_id [Integer]
  # @param event [PersonEvent, nil]
  # @param year [Integer]
  # @return [Boolean]
  def self.is_pvr_eligible?(person_id, event, year)
    return true if event&.may_request_stickers

    PersonTeam.have_pvr_eligible_team(person_id) || PersonSlot.pvr_eligible_signups?(person_id, year)
  end

  # Return the MVR submission deadline, and has it past?
  #
  # MVRDeadline is an admin-entered MM-DD string with no default, so it can be
  # blank or malformed. That used to raise ArgumentError out of Time.zone.parse
  # and take down every MVR-position signup and the vehicle dashboard with it.
  # An unset deadline now reads as "none configured" — nil, and NOT past, since
  # a deadline no one has set cannot have been missed. Callers already expect a
  # nil deadline (VehicleDashboard#days_until_mvr_deadline, full_datetime_format).
  #
  # @return [Array<ActiveSupport::TimeWithZone, Boolean>]

  def self.retrieve_mvr_deadline
    setting = Setting.get_value(Setting::MVR_DEADLINE)
    deadline = Time.zone.parse("#{Current.year}-#{setting} 23:59:59") if setting.present?
    return [nil, false] if deadline.nil?

    [deadline, Current.time > deadline]
  rescue ArgumentError
    [nil, false]
  end

  # Reconciles thru-* authorization rows for +year+ against the live team,
  # position, and slot tables. +person_ids+ nil scopes to everyone; +sources+
  # nil scopes to every thru-* source and entity. Empty lists do nothing.
  def self.sync(year:, person_ids: nil, sources: nil, authorized_by_id: nil)
    scoped_people = normalize_ids(person_ids)
    return if scoped_people == :empty

    scoped_sources = normalize_sources(sources)
    return if scoped_sources.empty?

    # Read existing rows BEFORE live tables so a concurrent sign-up or grant
    # committed mid-run is never mistaken for stale and deleted.
    existing = read_existing_thru_rows(year, scoped_people, scoped_sources)
    desired = read_live_thru_rows(year, scoped_people, scoped_sources)

    stale_ids = []
    changed_person_ids = Set.new
    existing.each do |key, id|
      next if desired.include?(key)

      stale_ids << id
      changed_person_ids << key.first
    end

    now = Time.current
    to_insert = []
    desired.each do |key|
      next if existing.key?(key)

      person_id, authorization_type, authorized_thru, entity_id = key
      changed_person_ids << person_id
      to_insert << {
        person_id:,
        year:,
        authorization_type:,
        authorized_thru:,
        entity_id:,
        authorized_by_id:,
        authorized_at: now
      }
    end

    stale_ids.each_slice(BATCH_SIZE) { |batch| PersonAuthorization.where(id: batch).delete_all }
    to_insert.each_slice(BATCH_SIZE) { |batch| PersonAuthorization.insert_all(batch) }

    if changed_person_ids.any?
      ActiveRecord.after_all_transactions_commit do
        changed_person_ids.each { |person_id| purge_cache(person_id, year) }
      end
    end
  end

  # Reconciles thru-signup rows for edited, moved, deactivated, or deleted
  # slots across every affected year from Current.year onward.
  def self.sync_slots(slot_ids, person_ids: nil, authorized_by_id: nil)
    ids = Array(slot_ids).compact.uniq
    return if ids.empty?

    scoped_people = normalize_ids(person_ids)
    return if scoped_people == :empty

    slot_years = Slot.where(id: ids).distinct.pluck(:begins_year)
    existing_scope = PersonAuthorization.where(authorized_thru: PersonAuthorization::THRU_SIGNUP, entity_id: ids)
    existing_scope = existing_scope.where(person_id: scoped_people) if scoped_people
    existing_years = existing_scope.distinct.pluck(:year)

    years = (slot_years | existing_years).select { |year| year >= Current.year }.sort
    years.each do |year|
      sync(
        year:,
        person_ids: scoped_people,
        sources: { PersonAuthorization::THRU_SIGNUP => ids },
        authorized_by_id:
      )
    end
  end

  # Records a manual authorization, returning the existing row if already set.
  def self.authorize(person_id:, year:, type:, authorized_by_id:, reason: nil)
    attrs = {
      person_id:,
      year:,
      authorization_type: type,
      authorized_thru: PersonAuthorization::MANUAL,
      entity_id: PersonAuthorization::NO_ENTITY
    }
    existing = PersonAuthorization.find_by(attrs)
    return existing if existing

    record = PersonAuthorization.new(**attrs, authorized_by_id:, authorized_at: Time.current)
    record.audit_user_id = authorized_by_id
    record.audit_reason = reason
    record.save!
    ActiveRecord.after_all_transactions_commit { purge_cache(person_id, year) }
    record
  rescue ActiveRecord::RecordNotUnique
    PersonAuthorization.find_by!(attrs)
  end

  # Destroys the manual authorization row only; leaves automatic and thru-* rows alone.
  def self.revoke(person_id:, year:, type:, reason: nil)
    record = PersonAuthorization.find_by(
      person_id:,
      year:,
      authorization_type: type,
      authorized_thru: PersonAuthorization::MANUAL,
      entity_id: PersonAuthorization::NO_ENTITY
    )
    return nil unless record

    record.audit_reason = reason
    record.destroy!
    ActiveRecord.after_all_transactions_commit { purge_cache(person_id, year) }
    record
  end

  class << self
    private

    def normalize_ids(ids)
      return nil if ids.nil?

      list = Array(ids).compact.uniq
      list.empty? ? :empty : list
    end

    def normalize_sources(sources)
      return THRU_SOURCES.index_with(nil) if sources.nil?

      normalized = {}
      sources.each do |source, ids|
        next unless THRU_SOURCES.include?(source)

        if ids.nil?
          normalized[source] = nil
        else
          list = Array(ids).compact.uniq
          normalized[source] = list unless list.empty?
        end
      end
      normalized
    end

    def read_existing_thru_rows(year, person_ids, sources)
      base = PersonAuthorization.where(year:)
      base = base.where(person_id: person_ids) if person_ids

      scope = if sources.values.all?(&:nil?)
                base.where(authorized_thru: sources.keys)
              else
                sources.map do |source, ids|
                  relation = base.where(authorized_thru: source)
                  ids.nil? ? relation : relation.where(entity_id: ids)
                end.reduce(:or)
              end

      existing = {}
      scope.pluck(:id, :person_id, :authorization_type, :authorized_thru, :entity_id)
           .each do |id, person_id, authorization_type, authorized_thru, entity_id|
        existing[[person_id, authorization_type, authorized_thru, entity_id]] = id
      end
      existing
    end

    def read_live_thru_rows(year, person_ids, sources)
      desired = Set.new

      if sources.key?(PersonAuthorization::THRU_TEAM)
        collect_live_team_rows(desired, person_ids, sources[PersonAuthorization::THRU_TEAM])
      end
      if sources.key?(PersonAuthorization::THRU_POSITION)
        collect_live_position_rows(desired, person_ids, sources[PersonAuthorization::THRU_POSITION])
      end
      if sources.key?(PersonAuthorization::THRU_SIGNUP)
        collect_live_signup_rows(desired, year, person_ids, sources[PersonAuthorization::THRU_SIGNUP])
      end

      desired
    end

    def collect_live_team_rows(desired, person_ids, team_ids)
      scope = PersonTeam.joins(:team)
                        .where(team: { active: true })
                        .merge(Team.where(mvr_eligible: true).or(Team.where(pvr_eligible: true)))
      scope = scope.where(person_id: person_ids) if person_ids
      scope = scope.where(team_id: team_ids) if team_ids

      team_table = Team.arel_table
      scope.pluck(:person_id, :team_id, team_table[:mvr_eligible], team_table[:pvr_eligible])
           .each do |person_id, team_id, mvr_eligible, pvr_eligible|
        desired << [person_id, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, team_id] if mvr_eligible
        desired << [person_id, PersonAuthorization::PERSONAL_VEHICLE, PersonAuthorization::THRU_TEAM, team_id] if pvr_eligible
      end
    end

    def collect_live_position_rows(desired, person_ids, position_ids)
      scope = PersonPosition.joins(:position)
                            .where(position: { active: true })
                            .merge(Position.where(mvr_eligible: true).or(Position.where(pvr_eligible: true)))
      scope = scope.where(person_id: person_ids) if person_ids
      scope = scope.where(position_id: position_ids) if position_ids

      position_table = Position.arel_table
      scope.pluck(:person_id, :position_id, position_table[:mvr_eligible], position_table[:pvr_eligible])
           .each do |person_id, position_id, mvr_eligible, pvr_eligible|
        desired << [person_id, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_POSITION, position_id] if mvr_eligible
        desired << [person_id, PersonAuthorization::PERSONAL_VEHICLE, PersonAuthorization::THRU_POSITION, position_id] if pvr_eligible
      end
    end

    def collect_live_signup_rows(desired, year, person_ids, slot_ids)
      scope = PersonSlot.joins(slot: :position)
                        .where(slot: { active: true, begins_year: year },
                               position: { active: true, mvr_signup_eligible: true })
      scope = scope.where(person_id: person_ids) if person_ids
      scope = scope.where(slot_id: slot_ids) if slot_ids

      scope.pluck(:person_id, :slot_id).each do |person_id, slot_id|
        desired << [person_id, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_SIGNUP, slot_id]
      end
    end
  end
end
