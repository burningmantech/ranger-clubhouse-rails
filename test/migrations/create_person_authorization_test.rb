# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261226000001_create_person_authorization.rb")

# The table is already present in the test schema, so only the conversion and
# down's flag restoration are exercised here.
class CreatePersonAuthorizationTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers

  MIGRATION = CreatePersonAuthorization

  setup do
    travel_to Time.zone.local(2026, 8, 15, 12, 0, 0)
    Current.reset

    PersonAuthorization.delete_all
    PersonEvent.delete_all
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
  end

  # =========================================================================
  # Manual rows (person_event flags + person-event-create / update)
  # =========================================================================

  test "converts every manual log shape including string ids, string years, and mixed flag values" do
    t_create = Time.zone.local(2020, 6, 1, 10, 0, 0)
    t_update = Time.zone.local(2025, 5, 2, 11, 0, 0)

    flag_event(@ranger, 2020, may_request_stickers: true, org_vehicle_insurance: true)
    log_row("person-event-create", person_id: @admin.id, target_person_id: @ranger.id, created_at: t_create,
            data: {
              person_id: @ranger.id.to_s,
              year: "2020",
              may_request_stickers: "1",
              org_vehicle_insurance: true,
              mvr_eligible: 0
            })

    flag_event(@other, 2025, org_vehicle_insurance: true, mvr_eligible: true)
    log_row("person-event-update", person_id: @admin.id, target_person_id: @other.id, created_at: t_update,
            data: {
              org_vehicle_insurance: [0, 1],
              mvr_eligible: ["0", "true"],
              may_request_stickers: [1, false],
              "person_id:year" => { person_id: @other.id.to_s, year: "2025" }
            })

    convert

    assert_auth(@ranger, 2020, PersonAuthorization::PERSONAL_VEHICLE, PersonAuthorization::MANUAL, 0,
                authorized_at: t_create, authorized_by_id: @admin.id)
    assert_auth(@ranger, 2020, PersonAuthorization::ORG_VEHICLE_INSURANCE, PersonAuthorization::MANUAL, 0,
                authorized_at: t_create, authorized_by_id: @admin.id)
    assert_auth(@other, 2025, PersonAuthorization::ORG_VEHICLE_INSURANCE, PersonAuthorization::MANUAL, 0,
                authorized_at: t_update, authorized_by_id: @admin.id)
    assert_auth(@other, 2025, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::MANUAL, 0,
                authorized_at: t_update, authorized_by_id: @admin.id)
    assert_equal 4, PersonAuthorization.count
  end

  test "manual flag decides existence: flag on with no log gets null metadata, flag off with log gets no row" do
    flag_event(@ranger, 2026, mvr_eligible: true)
    flag_event(@other, 2026, mvr_eligible: false)
    log_row("person-event-update", person_id: @admin.id, target_person_id: @other.id,
            created_at: Time.zone.local(2026, 7, 1, 12, 0, 0),
            data: { mvr_eligible: [false, true], "person_id:year" => { person_id: @other.id, year: 2026 } })

    output = capture_io { MIGRATION.new.send(:convert_authorizations) }.first

    assert_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::MANUAL, 0,
                authorized_at: nil, authorized_by_id: nil)
    assert_nil PersonAuthorization.find_by(person_id: @other.id, year: 2026,
                                           authorization_type: PersonAuthorization::MVR_ELIGIBLE)
    assert_includes output, "2026 mvr-eligible (manual): 1 rows written, 1 without log, 1 logged with flag off"
  end

  test "manual on, off, on keeps the second on and duplicate on rows keep the first" do
    t1 = Time.zone.local(2026, 2, 1, 10, 0, 0)
    t2 = Time.zone.local(2026, 3, 1, 10, 0, 0)
    t3 = Time.zone.local(2026, 4, 1, 10, 0, 0)
    t4 = Time.zone.local(2026, 4, 1, 10, 0, 5)

    flag_event(@ranger, 2026, may_request_stickers: true)
    log_row("person-event-create", person_id: @ranger.id, target_person_id: @ranger.id, created_at: t1,
            data: { person_id: @ranger.id, year: 2026, may_request_stickers: true })
    log_row("person-event-update", person_id: @admin.id, target_person_id: @ranger.id, created_at: t2,
            data: { may_request_stickers: [1, 0], "person_id:year" => { person_id: @ranger.id, year: 2026 } })
    log_row("person-event-update", person_id: @admin.id, target_person_id: @ranger.id, created_at: t3,
            data: { may_request_stickers: [0, 1], "person_id:year" => { person_id: @ranger.id, year: 2026 } })
    log_row("person-event-update", person_id: @other.id, target_person_id: @ranger.id, created_at: t4,
            data: { may_request_stickers: [1, true], "person_id:year" => { person_id: @ranger.id, year: 2026 } })

    convert

    assert_auth(@ranger, 2026, PersonAuthorization::PERSONAL_VEHICLE, PersonAuthorization::MANUAL, 0,
                authorized_at: t3, authorized_by_id: @admin.id)
  end

  test "skips deleted people in both manual and thru rows while keeping deleted actor ids" do
    deleted_id = Person.maximum(:id).to_i + 99_999
    t_flag = Time.zone.local(2026, 4, 1, 10, 0, 0)
    t_team = Time.zone.local(2026, 3, 1, 10, 0, 0)

    log_row("person-event-create", person_id: deleted_id, target_person_id: deleted_id, created_at: t_flag,
            data: { person_id: deleted_id, year: 2026, mvr_eligible: true })

    flag_event(@ranger, 2026, org_vehicle_insurance: true)
    log_row("person-event-update", person_id: deleted_id, target_person_id: @ranger.id, created_at: t_flag,
            data: { org_vehicle_insurance: [0, 1], "person_id:year" => { person_id: @ranger.id, year: 2026 } })

    @team.update_columns(active: true, mvr_eligible: true)
    log_row("team-update", person_id: deleted_id, created_at: Time.zone.local(2024, 2, 20, 9, 0, 0),
            data: { id: @team.id, mvr_eligible: [false, true] })
    log_row("person-team-add", person_id: deleted_id, target_person_id: deleted_id, created_at: t_team,
            data: { team_id: @team.id })
    PersonTeam.create!(person: @ranger, team: @team)
    log_row("person-team-add", person_id: deleted_id, target_person_id: @ranger.id, created_at: t_team,
            data: { team_id: @team.id })

    convert

    assert_nil PersonAuthorization.find_by(person_id: deleted_id)
    assert_auth(@ranger, 2026, PersonAuthorization::ORG_VEHICLE_INSURANCE, PersonAuthorization::MANUAL, 0,
                authorized_at: t_flag, authorized_by_id: deleted_id)
    assert_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id,
                authorized_at: t_team, authorized_by_id: deleted_id)
  end

  # =========================================================================
  # thru-team, thru-position, thru-signup
  # =========================================================================

  test "replays thru-team, thru-position, and thru-signup with latest of joined, checkbox, and Jan 1" do
    t_team_join = Time.zone.local(2024, 2, 1, 9, 0, 0)
    t_team_box = Time.zone.local(2024, 3, 10, 14, 0, 0)
    t_pos_box = Time.zone.local(2024, 2, 20, 10, 0, 0)
    t_pos_join = Time.zone.local(2024, 5, 5, 11, 0, 0)
    t_signup_box = Time.zone.local(2025, 1, 10, 8, 0, 0)
    t_signup_at = Time.zone.local(2025, 6, 15, 16, 30, 0)

    # Team: checkbox turned on AFTER joining in 2024 -> 2024 uses checkbox event; 2025 & 2026 use Jan 1 (nil actor).
    @team.update_columns(active: true, mvr_eligible: true)
    PersonTeam.create!(person: @ranger, team: @team)
    log_row("person-team-add", person_id: @other.id, target_person_id: @ranger.id, created_at: t_team_join,
            data: { team_id: @team.id.to_s })
    log_row("team-update", person_id: @admin.id, created_at: t_team_box,
            data: { id: @team.id.to_s, mvr_eligible: [false, true] })

    # Position: checkbox turned on BEFORE joining in 2024 -> 2024 uses join event; 2025 & 2026 use Jan 1 (nil actor).
    @position.update_columns(active: true, pvr_eligible: true)
    PersonPosition.create!(person: @ranger, position: @position)
    log_row("position-update", person_id: @admin.id, created_at: t_pos_box,
            data: { id: @position.id, pvr_eligible: [false, true] })
    log_row("person-position-add", person_id: @other.id, target_person_id: @ranger.id, created_at: t_pos_join,
            data: { position_ids: [@position.id.to_s] })

    # Signup position: mvr_signup_eligible turned on in 2025; active slot in 2025 with last person-slot-add actor.
    @other_position.update_columns(active: true, mvr_signup_eligible: true)
    log_row("position-update", person_id: @admin.id, created_at: t_signup_box,
            data: { id: @other_position.id, mvr_signup_eligible: [false, true] })
    slot_2025 = create_slot(@other_position, begins: Time.zone.local(2025, 8, 25, 10, 0, 0), active: true)
    MIGRATION::MigrationPersonSlot.create!(person_id: @ranger.id, slot_id: slot_2025.id, created_at: t_signup_at)
    log_row("person-slot-add", person_id: @ranger.id, target_person_id: @ranger.id,
            created_at: t_signup_at - 1.day, data: { slot_id: slot_2025.id.to_s })
    log_row("person-slot-add", person_id: @admin.id, target_person_id: @ranger.id,
            created_at: t_signup_at, data: { slot_id: slot_2025.id })

    # Signup with no person-slot-add row gets nil actor.
    slot_2026 = create_slot(@other_position, begins: Time.zone.local(2026, 8, 25, 10, 0, 0), active: true)
    t_signup_2026 = Time.zone.local(2026, 6, 1, 9, 0, 0)
    MIGRATION::MigrationPersonSlot.create!(person_id: @other.id, slot_id: slot_2026.id, created_at: t_signup_2026)

    convert

    # Team MVR
    assert_auth(@ranger, 2024, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id,
                authorized_at: t_team_box, authorized_by_id: @admin.id)
    assert_auth(@ranger, 2025, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id,
                authorized_at: Time.local(2025, 1, 1), authorized_by_id: nil)
    assert_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id,
                authorized_at: Time.local(2026, 1, 1), authorized_by_id: nil)

    # Position PVR
    assert_auth(@ranger, 2024, PersonAuthorization::PERSONAL_VEHICLE, PersonAuthorization::THRU_POSITION, @position.id,
                authorized_at: t_pos_join, authorized_by_id: @other.id)
    assert_auth(@ranger, 2025, PersonAuthorization::PERSONAL_VEHICLE, PersonAuthorization::THRU_POSITION, @position.id,
                authorized_at: Time.local(2025, 1, 1), authorized_by_id: nil)
    assert_auth(@ranger, 2026, PersonAuthorization::PERSONAL_VEHICLE, PersonAuthorization::THRU_POSITION, @position.id,
                authorized_at: Time.local(2026, 1, 1), authorized_by_id: nil)

    # Signups
    assert_auth(@ranger, 2025, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_SIGNUP, slot_2025.id,
                authorized_at: t_signup_at, authorized_by_id: @admin.id)
    assert_auth(@other, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_SIGNUP, slot_2026.id,
                authorized_at: t_signup_2026, authorized_by_id: nil)
  end

  test "supports singular position_id and array position_ids with string ids" do
    t_single = Time.zone.local(2024, 4, 1, 10, 0, 0)
    t_multi = Time.zone.local(2024, 5, 1, 10, 0, 0)

    @position.update_columns(active: true, mvr_eligible: true)
    @other_position.update_columns(active: true, mvr_eligible: true)
    PersonPosition.create!(person: @ranger, position: @position)
    PersonPosition.create!(person: @ranger, position: @other_position)

    log_row("position-update", person_id: @admin.id, created_at: Time.zone.local(2024, 2, 20, 9, 0, 0),
            data: { id: @position.id, mvr_eligible: [false, true] })
    log_row("position-update", person_id: @admin.id, created_at: Time.zone.local(2024, 2, 20, 9, 0, 0),
            data: { id: @other_position.id, mvr_eligible: [false, true] })

    # Old singular position_id shape
    log_row("person-position-add", person_id: @admin.id, target_person_id: @ranger.id, created_at: t_single,
            data: { position_id: @position.id.to_s })
    # Modern position_ids array shape with strings
    log_row("person-position-add", person_id: @other.id, target_person_id: @ranger.id, created_at: t_multi,
            data: { position_ids: [@other_position.id.to_s] })

    convert

    assert_auth(@ranger, 2024, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_POSITION, @position.id,
                authorized_at: t_single, authorized_by_id: @admin.id)
    assert_auth(@ranger, 2024, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_POSITION, @other_position.id,
                authorized_at: t_multi, authorized_by_id: @other.id)
  end

  test "checkbox turned off, post-cutoff update old_val, post-cutoff create, and checkbox first-year floor" do
    # 1. Turned on in 2024, turned off in 2025 -> 2024 only.
    @team.update_columns(active: true, mvr_eligible: false)
    PersonTeam.create!(person: @ranger, team: @team)
    log_row("team-update", person_id: @admin.id, created_at: Time.zone.local(2024, 3, 1, 10, 0, 0),
            data: { id: @team.id, mvr_eligible: [false, true] })
    log_row("team-update", person_id: @admin.id, created_at: Time.zone.local(2025, 3, 1, 10, 0, 0),
            data: { id: @team.id, mvr_eligible: [true, false] })

    # 2. Only update after 2024 cutoff: [true, false] in 2025 -> old_val is true at 2024-12-31!
    @other_team.update_columns(active: true, pvr_eligible: false)
    PersonTeam.create!(person: @ranger, team: @other_team)
    log_row("team-update", person_id: @admin.id, created_at: Time.zone.local(2025, 6, 1, 10, 0, 0),
            data: { id: @other_team.id, pvr_eligible: [true, false] })

    # 3. Position created in 2025 with mvr_eligible: true -> false at 2024-12-31, true in 2025 & 2026.
    @position.update_columns(active: true, mvr_eligible: true)
    PersonPosition.create!(person: @ranger, position: @position)
    t_pos_create = Time.zone.local(2025, 2, 1, 10, 0, 0)
    log_row("position-create", person_id: @admin.id, created_at: t_pos_create,
            data: { id: @position.id, active: true, mvr_eligible: true })

    # 4. mvr_signup_eligible with NO log at all (live true) must NOT yield a 2024 row (did not exist in 2024),
    #    but yields 2025 and 2026 rows.
    @other_position.update_columns(active: true, mvr_signup_eligible: true)
    slot_2024 = create_slot(@other_position, begins: Time.zone.local(2024, 8, 25, 10, 0, 0), active: true)
    slot_2025 = create_slot(@other_position, begins: Time.zone.local(2025, 8, 25, 10, 0, 0), active: true)
    MIGRATION::MigrationPersonSlot.create!(person_id: @ranger.id, slot_id: slot_2024.id,
                                           created_at: Time.zone.local(2024, 6, 1, 10, 0, 0))
    MIGRATION::MigrationPersonSlot.create!(person_id: @ranger.id, slot_id: slot_2025.id,
                                           created_at: Time.zone.local(2025, 6, 1, 10, 0, 0))

    convert

    # 1: 2024 only
    assert_auth(@ranger, 2024, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id,
                authorized_at: Time.zone.local(2024, 3, 1, 10, 0, 0), authorized_by_id: @admin.id)
    assert_no_auth(@ranger, 2025, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id)
    assert_no_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id)

    # 2: 2024 only (from old_val of 2025 update)
    assert_auth(@ranger, 2024, PersonAuthorization::PERSONAL_VEHICLE, PersonAuthorization::THRU_TEAM, @other_team.id,
                authorized_at: Time.local(2024, 1, 1), authorized_by_id: nil)
    assert_no_auth(@ranger, 2025, PersonAuthorization::PERSONAL_VEHICLE, PersonAuthorization::THRU_TEAM, @other_team.id)

    # 3: created in 2025 -> no 2024 row, yes 2025 & 2026
    assert_no_auth(@ranger, 2024, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_POSITION, @position.id)
    assert_auth(@ranger, 2025, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_POSITION, @position.id,
                authorized_at: t_pos_create, authorized_by_id: @admin.id)
    assert_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_POSITION, @position.id,
                authorized_at: Time.local(2026, 1, 1), authorized_by_id: nil)

    # 4: no 2024 signup row, yes 2025 signup row
    assert_no_auth(@ranger, 2024, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_SIGNUP, slot_2024.id)
    assert_auth(@ranger, 2025, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_SIGNUP, slot_2025.id,
                authorized_at: Time.zone.local(2025, 6, 1, 10, 0, 0), authorized_by_id: nil)
  end

  test "left and rejoined, first event is a removal, and grant with no log" do
    t_box = Time.zone.local(2024, 2, 20, 9, 0, 0)
    t_add_2024 = Time.zone.local(2024, 3, 1, 10, 0, 0)
    t_rem_2025 = Time.zone.local(2025, 4, 1, 10, 0, 0)
    t_rejoin_2026 = Time.zone.local(2026, 5, 1, 10, 0, 0)

    @team.update_columns(active: true, mvr_eligible: true)
    log_row("team-update", person_id: @admin.id, created_at: t_box,
            data: { id: @team.id, mvr_eligible: [false, true] })

    # @ranger: left in 2025, rejoined in 2026
    PersonTeam.create!(person: @ranger, team: @team)
    log_row("person-team-add", person_id: @admin.id, target_person_id: @ranger.id, created_at: t_add_2024,
            data: { team_id: @team.id })
    log_row("person-team-remove", person_id: @admin.id, target_person_id: @ranger.id, created_at: t_rem_2025,
            data: { team_id: @team.id })
    log_row("person-team-add", person_id: @other.id, target_person_id: @ranger.id, created_at: t_rejoin_2026,
            data: { team_id: @team.id })

    # @other: first event is a removal in 2025 -> held at end of 2024, not in 2025 or 2026
    log_row("person-team-remove", person_id: @admin.id, target_person_id: @other.id, created_at: t_rem_2025,
            data: { team_id: @team.id })

    # @admin: grant in live table with no membership log at all -> held in 2024, 2025, 2026
    PersonTeam.create!(person: @admin, team: @team)

    convert

    # @ranger: 2024 (add), no 2025, 2026 (rejoin)
    assert_auth(@ranger, 2024, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id,
                authorized_at: t_add_2024, authorized_by_id: @admin.id)
    assert_no_auth(@ranger, 2025, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id)
    assert_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id,
                authorized_at: t_rejoin_2026, authorized_by_id: @other.id)

    # @other: 2024 only (checkbox turned on 2024-02-20 > Jan 1 2024)
    assert_auth(@other, 2024, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id,
                authorized_at: t_box, authorized_by_id: @admin.id)
    assert_no_auth(@other, 2025, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id)
    assert_no_auth(@other, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id)

    # @admin: 2024 (checkbox date), 2025 (Jan 1), 2026 (Jan 1)
    assert_auth(@admin, 2024, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id,
                authorized_at: t_box, authorized_by_id: @admin.id)
    assert_auth(@admin, 2025, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id,
                authorized_at: Time.local(2025, 1, 1), authorized_by_id: nil)
    assert_auth(@admin, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id,
                authorized_at: Time.local(2026, 1, 1), authorized_by_id: nil)
  end

  test "past years freeze state even after live table changes or entity deletion, while current year trusts live tables" do
    deleted_team_id = Team.maximum(:id).to_i + 500
    t_box_2024 = Time.zone.local(2024, 2, 20, 9, 0, 0)
    t_join_2024 = Time.zone.local(2024, 3, 1, 10, 0, 0)

    # Deleted team: existed in 2024 and 2025 logs, gone from live team table in 2026.
    log_row("team-create", person_id: @admin.id, created_at: Time.zone.local(2023, 1, 1, 9, 0, 0),
            data: { id: deleted_team_id, active: true, mvr_eligible: false })
    log_row("team-update", person_id: @admin.id, created_at: t_box_2024,
            data: { id: deleted_team_id, mvr_eligible: [false, true] })
    log_row("person-team-add", person_id: @admin.id, target_person_id: @ranger.id, created_at: t_join_2024,
            data: { team_id: deleted_team_id })

    # Current year disagreement 1: live table has grant + checkbox ON, but log says removed & turned off.
    @team.update_columns(active: true, mvr_eligible: true)
    PersonTeam.create!(person: @ranger, team: @team)
    log_row("team-update", person_id: @admin.id, created_at: Time.zone.local(2026, 2, 1, 10, 0, 0),
            data: { id: @team.id, mvr_eligible: [true, false] })
    log_row("person-team-remove", person_id: @admin.id, target_person_id: @ranger.id,
            created_at: Time.zone.local(2026, 2, 2, 10, 0, 0), data: { team_id: @team.id })

    # Current year disagreement 2: log says added & eligible, but live table has neither.
    @other_team.update_columns(active: true, mvr_eligible: false)
    log_row("team-update", person_id: @admin.id, created_at: Time.zone.local(2025, 3, 1, 10, 0, 0),
            data: { id: @other_team.id, mvr_eligible: [false, true] })
    log_row("person-team-add", person_id: @admin.id, target_person_id: @other.id,
            created_at: Time.zone.local(2025, 3, 2, 10, 0, 0), data: { team_id: @other_team.id })

    convert

    # Deleted team replayed in 2024 & 2025, absent in 2026 (live table decides).
    assert_auth(@ranger, 2024, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, deleted_team_id,
                authorized_at: t_join_2024, authorized_by_id: @admin.id)
    assert_auth(@ranger, 2025, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, deleted_team_id,
                authorized_at: Time.local(2025, 1, 1), authorized_by_id: nil)
    assert_no_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, deleted_team_id)

    # Current year disagreement 1: live table wins -> 2026 row exists, dated Jan 1 (stale log ignored).
    assert_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @team.id,
                authorized_at: Time.local(2026, 1, 1), authorized_by_id: nil)

    # Current year disagreement 2: 2025 frozen as eligible, 2026 absent because live table is off.
    assert_auth(@other, 2025, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @other_team.id,
                authorized_at: Time.zone.local(2025, 3, 2, 10, 0, 0), authorized_by_id: @admin.id)
    assert_no_auth(@other, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::THRU_TEAM, @other_team.id)
  end

  test "two sources produce two rows and inactive team, position, or slot produces none" do
    # Two eligible teams give two rows for the same person, year, and type.
    @team.update_columns(active: true, mvr_eligible: true)
    @other_team.update_columns(active: true, mvr_eligible: true)
    PersonTeam.create!(person: @ranger, team: @team)
    PersonTeam.create!(person: @ranger, team: @other_team)

    # Inactive team, inactive position, and inactive slot produce nothing.
    inactive_team = teams(:inactive_cadre)
    inactive_team.update_columns(active: false, mvr_eligible: true, pvr_eligible: true)
    PersonTeam.create!(person: @other, team: inactive_team)

    @position.update_columns(active: false, mvr_eligible: true, pvr_eligible: true, mvr_signup_eligible: true)
    PersonPosition.create!(person: @other, position: @position)
    slot_on_inactive_pos = create_slot(@position, begins: Time.zone.local(2026, 8, 25, 10, 0, 0), active: true)
    MIGRATION::MigrationPersonSlot.create!(person_id: @other.id, slot_id: slot_on_inactive_pos.id,
                                           created_at: Time.zone.local(2026, 6, 1, 10, 0, 0))

    @other_position.update_columns(active: true, mvr_signup_eligible: true)
    inactive_slot = create_slot(@other_position, begins: Time.zone.local(2026, 8, 26, 10, 0, 0), active: false)
    MIGRATION::MigrationPersonSlot.create!(person_id: @other.id, slot_id: inactive_slot.id,
                                           created_at: Time.zone.local(2026, 6, 1, 10, 0, 0))

    convert

    assert_equal [@team.id, @other_team.id].sort,
                 PersonAuthorization.where(person_id: @ranger.id, year: 2026,
                                           authorization_type: PersonAuthorization::MVR_ELIGIBLE,
                                           authorized_thru: PersonAuthorization::THRU_TEAM)
                                    .pluck(:entity_id).sort
    assert_empty PersonAuthorization.where(person_id: @other.id)
  end

  test "ignores malformed log data without failing" do
    t_valid = Time.zone.local(2026, 6, 1, 12, 0, 0)
    insert_raw_log("person-event-update", data: nil)
    insert_raw_log("person-event-update", data: "{not json mvr_eligible")
    insert_raw_log("person-event-update", data: '["mvr_eligible"]')
    insert_raw_log("team-update", data: '{"mvr_eligible":"maybe","id":"bad"}')
    insert_raw_log("person-position-add", data: '{"position_ids":"not-an-array"}')
    insert_raw_log("person-slot-add", data: "{broken")

    flag_event(@ranger, 2026, mvr_eligible: true)
    log_row("person-event-update", person_id: @admin.id, target_person_id: @ranger.id, created_at: t_valid,
            data: { mvr_eligible: [0, 1], "person_id:year" => { person_id: @ranger.id, year: 2026 } })

    convert

    assert_auth(@ranger, 2026, PersonAuthorization::MVR_ELIGIBLE, PersonAuthorization::MANUAL, 0,
                authorized_at: t_valid, authorized_by_id: @admin.id)
  end

  test "running the conversion a second time changes nothing" do
    t_flag = Time.zone.local(2026, 5, 1, 12, 0, 0)
    flag_event(@ranger, 2026, mvr_eligible: true)
    log_row("person-event-update", person_id: @admin.id, target_person_id: @ranger.id, created_at: t_flag,
            data: { mvr_eligible: [false, true], "person_id:year" => { person_id: @ranger.id, year: 2026 } })

    @team.update_columns(active: true, mvr_eligible: true)
    PersonTeam.create!(person: @ranger, team: @team)
    log_row("team-update", person_id: @admin.id, created_at: Time.zone.local(2026, 3, 1, 10, 0, 0),
            data: { id: @team.id, mvr_eligible: [false, true] })

    convert
    snapshot = PersonAuthorization.order(:id).pluck(
      :id, :person_id, :year, :authorization_type, :authorized_thru, :entity_id, :authorized_at, :authorized_by_id
    )

    output = capture_io { MIGRATION.new.send(:convert_authorizations) }.first

    assert_equal snapshot, PersonAuthorization.order(:id).pluck(
      :id, :person_id, :year, :authorization_type, :authorized_thru, :entity_id, :authorized_at, :authorized_by_id
    )
    assert_includes output, "2026 mvr-eligible (manual): 0 rows written"
    assert_includes output, "2026 mvr-eligible (thru-team): 0 rows written"
  end

  test "down copies manual rows back into person_event flags, clears missing ones, ignores non-manual rows, and leaves timestamps" do
    confirmed_at = Time.zone.local(2026, 7, 1, 9, 30, 0)
    flag_event(@ranger, 2026,
               may_request_stickers: true,
               org_vehicle_insurance: false,
               mvr_eligible: true,
               ignore_mvr: true,
               timesheet_confirmed_at: confirmed_at)

    # @ranger keeps org_vehicle_insurance (manual) and has a thru-team mvr-eligible (not manual!).
    PersonAuthorization.create!(
      person: @ranger,
      year: 2026,
      authorization_type: PersonAuthorization::ORG_VEHICLE_INSURANCE,
      authorized_thru: PersonAuthorization::MANUAL
    )
    PersonAuthorization.create!(
      person: @ranger,
      year: 2026,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::THRU_TEAM,
      entity_id: @team.id
    )

    # @other has no person_event row for 2027, with manual personal-vehicle + mvr-eligible,
    # plus an automatic org-vehicle-insurance row (must NOT set the flag).
    PersonAuthorization.create!(
      person: @other,
      year: 2027,
      authorization_type: PersonAuthorization::PERSONAL_VEHICLE,
      authorized_thru: PersonAuthorization::MANUAL
    )
    PersonAuthorization.create!(
      person: @other,
      year: 2027,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::MANUAL
    )
    PersonAuthorization.create!(
      person: @other,
      year: 2027,
      authorization_type: PersonAuthorization::ORG_VEHICLE_INSURANCE,
      authorized_thru: PersonAuthorization::AUTOMATIC
    )

    restore

    ranger_event = MIGRATION::MigrationPersonEvent.find_by(person_id: @ranger.id, year: 2026)
    assert ranger_event.org_vehicle_insurance
    assert_not ranger_event.may_request_stickers
    assert_not ranger_event.mvr_eligible
    assert ranger_event.ignore_mvr
    assert_equal confirmed_at, ranger_event.timesheet_confirmed_at

    other_event = MIGRATION::MigrationPersonEvent.find_by(person_id: @other.id, year: 2027)
    assert_not_nil other_event
    assert other_event.may_request_stickers
    assert other_event.mvr_eligible
    assert_not other_event.org_vehicle_insurance
  end

  private

  def convert = ActiveRecord::Migration.suppress_messages { MIGRATION.new.send(:convert_authorizations) }

  def restore = ActiveRecord::Migration.suppress_messages { MIGRATION.new.send(:restore_flags) }

  def flag_event(person, year, **flags)
    MIGRATION::MigrationPersonEvent.insert_all([{ person_id: person.id, year: }])
    MIGRATION::MigrationPersonEvent.where(person_id: person.id, year:).update_all(flags) if flags.any?
  end

  def log_row(event, person_id:, created_at:, data:, target_person_id: nil)
    MIGRATION::MigrationActionLog.create!(
      event:,
      person_id:,
      target_person_id:,
      message: "",
      data: data.to_json,
      created_at:
    )
  end

  def insert_raw_log(event, data:)
    MIGRATION::MigrationActionLog.create!(
      event:,
      person_id: @ranger.id,
      target_person_id: @ranger.id,
      message: "",
      data:,
      created_at: Time.zone.local(2026, 6, 1, 12, 0, 0)
    )
  end

  def create_slot(position, begins:, active:)
    Slot.create!(
      position:,
      begins:,
      ends: begins + 2.hours,
      begins_year: begins.year,
      max: 10,
      active:
    )
  end

  def assert_auth(person, year, type, thru, entity_id, authorized_at:, authorized_by_id:)
    row = PersonAuthorization.find_by(
      person_id: person.id,
      year:,
      authorization_type: type,
      authorized_thru: thru,
      entity_id:
    )
    assert_not_nil row, "expected person_authorization for #{person.id}, #{year}, #{type}, #{thru}, #{entity_id}"
    if authorized_at.nil?
      assert_nil row.authorized_at
    else
      assert_equal authorized_at, row.authorized_at
    end
    if authorized_by_id.nil?
      assert_nil row.authorized_by_id
    else
      assert_equal authorized_by_id, row.authorized_by_id
    end
  end

  def assert_no_auth(person, year, type, thru, entity_id)
    row = PersonAuthorization.find_by(
      person_id: person.id,
      year:,
      authorization_type: type,
      authorized_thru: thru,
      entity_id:
    )
    assert_nil row, "unexpected person_authorization for #{person.id}, #{year}, #{type}, #{thru}, #{entity_id}"
  end
end
