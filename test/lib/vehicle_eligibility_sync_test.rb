# frozen_string_literal: true

require "test_helper"

class VehicleEligibilitySyncTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers
  include CacheTestHelper

  setup do
    travel_to Time.zone.local(2026, 6, 15, 12, 0, 0)
    Current.reset
    Rails.cache.clear

    PersonAuthorization.delete_all
    PersonSlot.delete_all
    PersonTeam.delete_all
    PersonPosition.delete_all
    Slot.delete_all
    ActionLog.delete_all
    Team.update_all(active: true, mvr_eligible: false, pvr_eligible: false)
    Position.update_all(active: true, mvr_eligible: false, pvr_eligible: false, mvr_signup_eligible: false)

    @ranger = person(:active_ranger)
    @other = person(:echelon_ranger)
    @admin = person(:inactive_ranger)
    @team = teams(:council_cadre)
    @other_team = teams(:khaki_team)
    @position = positions(:council_manager)
    @other_position = positions(:khaki_supervisor)
  end

  teardown do
    Current.reset
    travel_back
    Rails.cache.clear
  end

  # =========================================================================
  # VehicleEligibility.sync
  # =========================================================================

  test "sync gains and loses thru-team, thru-position, and thru-signup rows with no action_logs" do
    @team.update_columns(active: true, mvr_eligible: true, pvr_eligible: true)
    @position.update_columns(active: true, mvr_eligible: true, pvr_eligible: true)
    @other_position.update_columns(active: true, mvr_signup_eligible: true)

    PersonTeam.create!(person: @ranger, team: @team)
    PersonPosition.create!(person: @ranger, position: @position)
    # Holding an mvr_signup_eligible position alone grants nothing; a sign-up grants mvr-eligible only.
    PersonPosition.create!(person: @other, position: @other_position)
    slot = create_slot(@other_position, begins: Time.zone.local(2026, 8, 25, 10, 0, 0))
    PersonSlot.create!(person: @ranger, slot:)

    ActionLog.delete_all

    assert_no_difference -> { ActionLog.count } do
      VehicleEligibility.sync(year: 2026, authorized_by_id: @admin.id)
    end

    assert_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id,
                by: @admin.id, at: Time.current)
    assert_auth(@ranger, 2026, PersonAuthorization::PERSONAL_VEHICLE, PersonAuthorization::THRU_TEAM, @team.id,
                by: @admin.id, at: Time.current)
    assert_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_POSITION, @position.id,
                by: @admin.id, at: Time.current)
    assert_auth(@ranger, 2026, PersonAuthorization::PERSONAL_VEHICLE, PersonAuthorization::THRU_POSITION, @position.id,
                by: @admin.id, at: Time.current)
    assert_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_SIGNUP, slot.id,
                by: @admin.id, at: Time.current)
    assert_no_auth(@ranger, 2026, PersonAuthorization::PERSONAL_VEHICLE, PersonAuthorization::THRU_SIGNUP, slot.id)
    assert_empty PersonAuthorization.where(person_id: @other.id)

    # Removing every source clears every row without writing action_logs.
    PersonTeam.delete_all
    PersonPosition.delete_all
    PersonSlot.delete_all
    ActionLog.delete_all

    assert_no_difference -> { ActionLog.count } do
      VehicleEligibility.sync(year: 2026)
    end

    assert_empty PersonAuthorization.where(year: 2026)
  end

  test "sync removes rows when checkboxes turn off or team, position, or slot becomes inactive" do
    @team.update_columns(active: true, mvr_eligible: true)
    @position.update_columns(active: true, pvr_eligible: true)
    @other_position.update_columns(active: true, mvr_signup_eligible: true)
    PersonTeam.create!(person: @ranger, team: @team)
    PersonPosition.create!(person: @ranger, position: @position)
    slot = create_slot(@other_position, begins: Time.zone.local(2026, 8, 25, 10, 0, 0))
    PersonSlot.create!(person: @ranger, slot:)

    VehicleEligibility.sync(year: 2026)
    assert_equal 3, PersonAuthorization.count

    # Checkbox off on team, inactive position, inactive slot.
    @team.update_columns(mvr_eligible: false)
    @position.update_columns(active: false)
    slot.update_columns(active: false)

    VehicleEligibility.sync(year: 2026)
    assert_empty PersonAuthorization.all

    # Inactive team and inactive signup position also produce nothing.
    @team.update_columns(active: false, mvr_eligible: true)
    @other_position.update_columns(active: false)
    slot.update_columns(active: true)

    VehicleEligibility.sync(year: 2026)
    assert_empty PersonAuthorization.all
  end

  test "two eligible teams create two rows and losing one leaves the other intact" do
    @team.update_columns(active: true, mvr_eligible: true)
    @other_team.update_columns(active: true, mvr_eligible: true)
    PersonTeam.create!(person: @ranger, team: @team)
    PersonTeam.create!(person: @ranger, team: @other_team)

    VehicleEligibility.sync(year: 2026, authorized_by_id: @admin.id)
    kept_before = PersonAuthorization.find_by!(
      person_id: @ranger.id, year: 2026,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::THRU_TEAM, entity_id: @other_team.id
    )

    PersonTeam.where(person_id: @ranger.id, team_id: @team.id).delete_all
    travel 2.hours
    VehicleEligibility.sync(year: 2026, authorized_by_id: @other.id)

    assert_no_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id)
    kept_after = PersonAuthorization.find(kept_before.id)
    assert_equal kept_before.authorized_at, kept_after.authorized_at
    assert_equal @admin.id, kept_after.authorized_by_id
  end

  test "sync leaves past years, manual rows, and automatic rows untouched, and populates a new year" do
    past_row = PersonAuthorization.create!(
      person: @ranger, year: 2025,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::THRU_TEAM, entity_id: @team.id
    )
    manual_row = PersonAuthorization.create!(
      person: @ranger, year: 2026,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::MANUAL
    )
    auto_row = PersonAuthorization.create!(
      person: @ranger, year: 2026,
      authorization_type: PersonAuthorization::ORG_VEHICLE_INSURANCE,
      authorized_thru: PersonAuthorization::AUTOMATIC
    )

    @team.update_columns(active: true, mvr_eligible: true)
    @position.update_columns(active: true, pvr_eligible: true)
    PersonTeam.create!(person: @ranger, team: @team)
    PersonPosition.create!(person: @ranger, position: @position)

    VehicleEligibility.sync(year: 2026)
    VehicleEligibility.sync(year: 2027)

    assert PersonAuthorization.exists?(past_row.id)
    assert PersonAuthorization.exists?(manual_row.id)
    assert PersonAuthorization.exists?(auto_row.id)
    assert_auth(@ranger, 2027, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id,
                by: nil, at: Time.current)
    assert_auth(@ranger, 2027, PersonAuthorization::PERSONAL_VEHICLE, PersonAuthorization::THRU_POSITION, @position.id,
                by: nil, at: Time.current)
  end

  test "second sync run changes nothing and keeps ids, timestamps, and actors" do
    @team.update_columns(active: true, mvr_eligible: true)
    PersonTeam.create!(person: @ranger, team: @team)

    VehicleEligibility.sync(year: 2026, authorized_by_id: @admin.id)
    snapshot = PersonAuthorization.order(:id).pluck(:id, :authorized_at, :authorized_by_id)

    travel 1.hour
    VehicleEligibility.sync(year: 2026, authorized_by_id: @other.id)

    assert_equal snapshot, PersonAuthorization.order(:id).pluck(:id, :authorized_at, :authorized_by_id)
  end

  test "scoping by person_ids and sources leaves everything outside the scope alone, and empty lists do nothing" do
    @team.update_columns(active: true, mvr_eligible: true)
    @other_team.update_columns(active: true, mvr_eligible: true)
    @position.update_columns(active: true, pvr_eligible: true)

    PersonTeam.create!(person: @ranger, team: @team)
    PersonTeam.create!(person: @ranger, team: @other_team)
    PersonTeam.create!(person: @other, team: @team)
    PersonPosition.create!(person: @ranger, position: @position)

    # Stale row outside scope that must survive scoped syncs and empty-list syncs.
    stale_other_person = PersonAuthorization.create!(
      person: @other, year: 2026,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::THRU_TEAM, entity_id: @other_team.id
    )

    # Empty lists must never widen to everything.
    VehicleEligibility.sync(year: 2026, person_ids: [])
    VehicleEligibility.sync(year: 2026, sources: {})
    VehicleEligibility.sync(year: 2026, sources: { PersonAuthorization::THRU_TEAM => [] })
    assert_equal [stale_other_person.id], PersonAuthorization.pluck(:id)

    # Scope to @ranger + @team only.
    VehicleEligibility.sync(
      year: 2026,
      person_ids: [@ranger.id],
      sources: { PersonAuthorization::THRU_TEAM => [@team.id] },
      authorized_by_id: @admin.id
    )

    assert_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id,
                by: @admin.id, at: Time.current)
    assert_no_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @other_team.id)
    assert_no_auth(@ranger, 2026, PersonAuthorization::PERSONAL_VEHICLE, PersonAuthorization::THRU_POSITION, @position.id)
    assert_no_auth(@other, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id)
    assert PersonAuthorization.exists?(stale_other_person.id)
  end

  test "sync purges menu cache only for changed people after transaction commits" do
    @team.update_columns(active: true, mvr_eligible: true)
    PersonTeam.create!(person: @ranger, team: @team)

    with_cache_store do |cache|
      ranger_key = VehicleEligibility.cache_key(@ranger.id, 2026)
      other_key = VehicleEligibility.cache_key(@other.id, 2026)
      cache.write(ranger_key, false)
      cache.write(other_key, false)

      ActiveRecord::Base.transaction do
        VehicleEligibility.sync(year: 2026)
        assert cache.exist?(ranger_key), "cache should wait until the transaction commits"
        raise ActiveRecord::Rollback
      end
      assert cache.exist?(ranger_key), "rolled-back sync must not purge cache"

      ActiveRecord::Base.transaction do
        VehicleEligibility.sync(year: 2026)
      end

      assert_not cache.exist?(ranger_key), "changed person's cache should be purged after commit"
      assert cache.exist?(other_key), "unchanged person's cache must stay"
    end
  end

  # =========================================================================
  # VehicleEligibility.sync_slots
  # =========================================================================

  test "sync_slots handles a slot moved to next year, a deleted slot, and ignores past years" do
    @other_position.update_columns(active: true, mvr_signup_eligible: true)
    slot = create_slot(@other_position, begins: Time.zone.local(2026, 8, 25, 10, 0, 0))
    PersonSlot.create!(person: @ranger, slot:)

    past_slot = create_slot(@other_position, begins: Time.zone.local(2025, 8, 25, 10, 0, 0))
    past_row = PersonAuthorization.create!(
      person: @ranger, year: 2025,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::THRU_SIGNUP, entity_id: past_slot.id
    )

    VehicleEligibility.sync_slots([slot.id], authorized_by_id: @admin.id)
    assert_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_SIGNUP, slot.id,
                by: @admin.id, at: Time.current)

    # Move slot to 2027: removes 2026 row and creates 2027 row.
    slot.update!(begins: Time.zone.local(2027, 8, 25, 10, 0, 0), ends: Time.zone.local(2027, 8, 25, 12, 0, 0))
    VehicleEligibility.sync_slots([slot.id], authorized_by_id: @other.id)

    assert_no_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_SIGNUP, slot.id)
    assert_auth(@ranger, 2027, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_SIGNUP, slot.id,
                by: @other.id, at: Time.current)

    # Delete slot: removes 2027 row.
    deleted_id = slot.id
    slot.destroy!
    VehicleEligibility.sync_slots([deleted_id], authorized_by_id: @admin.id)
    assert_no_auth(@ranger, 2027, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_SIGNUP, deleted_id)

    # Past-year slot deleted: past-year row untouched.
    past_slot_id = past_slot.id
    past_slot.destroy!
    VehicleEligibility.sync_slots([past_slot_id], authorized_by_id: @admin.id)
    assert PersonAuthorization.exists?(past_row.id)
  end

  # =========================================================================
  # VehicleEligibility.authorize and revoke
  # =========================================================================

  test "authorize creates manual row with audit log and cache purge, and repeats or races return existing" do
    with_cache_store do |cache|
      key = VehicleEligibility.cache_key(@ranger.id, 2026)
      cache.write(key, false)

      record = nil
      assert_difference -> { ActionLog.where(event: "person-authorization-create").count }, 1 do
        record = VehicleEligibility.authorize(
          person_id: @ranger.id,
          year: 2026,
          type: PersonAuthorization::MVR_ELIGIBLE,
          authorized_by_id: @admin.id,
          reason: "Approved by admin"
        )
      end

      assert_equal PersonAuthorization::MANUAL, record.authorized_thru
      assert_equal PersonAuthorization::NO_ENTITY, record.entity_id
      assert_equal @admin.id, record.authorized_by_id
      assert_equal Time.current, record.authorized_at
      assert_not cache.exist?(key)

      log = ActionLog.where(event: "person-authorization-create").last
      assert_equal @admin.id, log.person_id
      assert_equal @ranger.id, log.target_person_id
      assert_equal "Approved by admin", log.message

      # Repeat call returns the existing row and writes no second log.
      assert_no_difference -> { ActionLog.count } do
        again = VehicleEligibility.authorize(
          person_id: @ranger.id,
          year: 2026,
          type: PersonAuthorization::MVR_ELIGIBLE,
          authorized_by_id: @other.id
        )
        assert_equal record.id, again.id
      end

      # Racing insert hitting RecordNotUnique returns the existing row.
      original_find_by = PersonAuthorization.method(:find_by)
      calls = 0
      PersonAuthorization.define_singleton_method(:find_by) do |*args, **kwargs|
        calls += 1
        (calls == 1) ? nil : original_find_by.call(*args, **kwargs)
      end
      begin
        raced = VehicleEligibility.authorize(
          person_id: @ranger.id,
          year: 2026,
          type: PersonAuthorization::MVR_ELIGIBLE,
          authorized_by_id: @other.id
        )
        assert_equal record.id, raced.id
      ensure
        PersonAuthorization.define_singleton_method(:find_by, original_find_by)
      end
    end
  end

  test "revoke destroys only the manual row with audit log and leaves thru-* and automatic rows alone" do
    thru_row = PersonAuthorization.create!(
      person: @ranger, year: 2026,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::THRU_TEAM, entity_id: @team.id
    )
    auto_row = PersonAuthorization.create!(
      person: @ranger, year: 2026,
      authorization_type: PersonAuthorization::ORG_VEHICLE_INSURANCE,
      authorized_thru: PersonAuthorization::AUTOMATIC
    )
    manual_row = VehicleEligibility.authorize(
      person_id: @ranger.id, year: 2026,
      type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_by_id: @admin.id
    )

    Current.person = @admin
    ActionLog.delete_all

    with_cache_store do |cache|
      key = VehicleEligibility.cache_key(@ranger.id, 2026)
      cache.write(key, true)

      destroyed = nil
      assert_difference -> { ActionLog.where(event: "person-authorization-delete").count }, 1 do
        destroyed = VehicleEligibility.revoke(
          person_id: @ranger.id, year: 2026,
          type: PersonAuthorization::MVR_ELIGIBLE,
          reason: "Revoked manually"
        )
      end

      assert_equal manual_row.id, destroyed.id
      assert_not PersonAuthorization.exists?(manual_row.id)
      assert PersonAuthorization.exists?(thru_row.id)
      assert PersonAuthorization.exists?(auto_row.id)
      assert_not cache.exist?(key)

      log = ActionLog.where(event: "person-authorization-delete").last
      assert_equal "Revoked manually", log.message
      assert_equal @ranger.id, log.target_person_id

      # Revoking when no manual row exists returns nil and leaves automatic rows intact.
      assert_no_difference -> { ActionLog.count } do
        assert_nil VehicleEligibility.revoke(
          person_id: @ranger.id, year: 2026,
          type: PersonAuthorization::ORG_VEHICLE_INSURANCE
        )
      end
      assert PersonAuthorization.exists?(auto_row.id)
    end
  end

  # =========================================================================
  # Callers: ActiveRecordSlotStore, PersonTeam, PersonPosition, TeamManagement, PositionManagement
  # =========================================================================

  test "ActiveRecordSlotStore insert_signup and delete_signup sync thru-signup with actor" do
    @other_position.update_columns(active: true, mvr_signup_eligible: true)
    slot = create_slot(@other_position, begins: Time.zone.local(2026, 8, 25, 10, 0, 0))
    store = Scheduling::ActiveRecordSlotStore.new

    Current.person = @admin
    assert_equal Scheduling::STATUS_SUCCESS, store.insert_signup(@ranger.id, slot.id, force: true)
    assert_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_SIGNUP, slot.id,
                by: @admin.id, at: Time.current)

    assert_equal Scheduling::STATUS_SUCCESS, store.delete_signup(@ranger.id, slot.reload, reason: "dropped")
    assert_no_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_SIGNUP, slot.id)
  end

  test "PersonTeam add_person and remove_person sync thru-team with actor" do
    @team.update_columns(active: true, mvr_eligible: true)
    Current.person = @admin

    PersonTeam.add_person(@team.id, @ranger.id, "joined")
    assert_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id,
                by: @admin.id, at: Time.current)

    PersonTeam.remove_person(@team.id, @ranger.id, "left")
    assert_no_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id)
  end

  test "PersonPosition add_ids_to_person and remove_ids_from_person sync thru-position with actor" do
    @position.update_columns(active: true, pvr_eligible: true)
    Current.person = @admin

    PersonPosition.add_ids_to_person(@ranger.id, [@position.id], "granted")
    assert_auth(@ranger, 2026, PersonAuthorization::PERSONAL_VEHICLE, PersonAuthorization::THRU_POSITION, @position.id,
                by: @admin.id, at: Time.current)

    PersonPosition.remove_ids_from_person(@ranger.id, [@position.id], "revoked")
    assert_no_auth(@ranger, 2026, PersonAuthorization::PERSONAL_VEHICLE, PersonAuthorization::THRU_POSITION, @position.id)
  end

  test "TeamManagement save and destroy sync thru-team with actor" do
    team = Team.create!(title: "Sync Team", type: Team::TYPE_TEAM, active: true,
                        mvr_eligible: false, pvr_eligible: false)
    PersonTeam.create!(person: @ranger, team:)
    Current.person = @admin

    team.mvr_eligible = true
    assert TeamManagement.save(team)
    assert_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, team.id,
                by: @admin.id, at: Time.current)

    assert TeamManagement.destroy(team)
    assert_no_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, team.id)
  end

  test "PositionManagement save and destroy sync both thru-position and thru-signup with actor" do
    pos = Position.create!(title: "Sync Position", type: Position::TYPE_FRONTLINE, active: true,
                           mvr_eligible: false, pvr_eligible: false, mvr_signup_eligible: false)
    PersonPosition.create!(person: @ranger, position: pos)
    slot = create_slot(pos, begins: Time.zone.local(2026, 8, 25, 10, 0, 0))
    PersonSlot.create!(person: @other, slot:)
    Current.person = @admin

    pos.pvr_eligible = true
    pos.mvr_signup_eligible = true
    assert PositionManagement.save(pos)

    assert_auth(@ranger, 2026, PersonAuthorization::PERSONAL_VEHICLE, PersonAuthorization::THRU_POSITION, pos.id,
                by: @admin.id, at: Time.current)
    assert_auth(@other, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_SIGNUP, slot.id,
                by: @admin.id, at: Time.current)

    assert PositionManagement.destroy(pos)
    assert_no_auth(@ranger, 2026, PersonAuthorization::PERSONAL_VEHICLE, PersonAuthorization::THRU_POSITION, pos.id)
    assert_no_auth(@other, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_SIGNUP, slot.id)
  end

  private

  def create_slot(position, begins:, active: true)
    Slot.create!(
      position:,
      begins:,
      ends: begins + 2.hours,
      max: 10,
      active:
    )
  end

  def assert_auth(person, year, type, thru, entity_id, by:, at:)
    row = PersonAuthorization.find_by(
      person_id: person.id,
      year:,
      authorization_type: type,
      authorized_thru: thru,
      entity_id:
    )
    assert_not_nil row, "expected authorization for #{person.id}, #{year}, #{type}, #{thru}, #{entity_id}"
    if by.nil?
      assert_nil row.authorized_by_id
    else
      assert_equal by, row.authorized_by_id
    end
    assert_equal at, row.authorized_at
  end

  def assert_no_auth(person, year, type, thru, entity_id)
    assert_nil PersonAuthorization.find_by(
      person_id: person.id,
      year:,
      authorization_type: type,
      authorized_thru: thru,
      entity_id:
    )
  end
end
