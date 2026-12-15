# frozen_string_literal: true

require "test_helper"

class LeadershipLedgerTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers
  include TimesheetAdminTestHelper # ensure_role / grant_role

  setup do
    travel_to Time.zone.local(2026, 8, 15, 12, 0, 0)
    Current.reset
    Current.groundhog_day_time = nil
    Current.person = person(:auditor_ranger)
    ensure_role(Role::ADMIN, "Admin")

    @ranger = person(:active_ranger)
    @other_ranger = person(:ranger_with_custom_gender)
    @third_ranger = person(:inactive_ranger)

    @cadre = teams(:mentor_cadre)
    @delegation = teams(:khaki_team)
    @plain_team = teams(:dirt_team)
    @inactive_cadre = teams(:inactive_cadre)
  end

  teardown do
    Current.groundhog_day_time = nil
    Current.person = nil
    Current.reset
    travel_back
  end

  # ==========================================================================
  # Access
  # ==========================================================================

  test "an Admin may write to every team and to typed team names" do
    admin = person(:retired_ranger)
    grant_role(admin, Role::ADMIN)

    access = LeadershipLedger::Access.new(admin)

    assert access.admin?
    assert access.any?
    assert access.writes?(@cadre.id)
    assert access.writes?(@plain_team.id.to_s)
    assert access.writes?(nil)
    assert_equal Team.pluck(:id).sort, access.teams.pluck(:id).sort
  end

  test "a member of a cadre or delegation may write to those teams, including inactive cadres, and accepts string ids" do
    member = person(:retired_ranger)
    PersonTeam.create!(person_id: member.id, team_id: @cadre.id)
    PersonTeam.create!(person_id: member.id, team_id: @delegation.id)
    PersonTeam.create!(person_id: member.id, team_id: @inactive_cadre.id)

    access = LeadershipLedger::Access.new(member)

    assert_not access.admin?
    assert access.any?
    assert access.writes?(@cadre.id)
    assert access.writes?(@delegation.id.to_s)
    assert access.writes?(@inactive_cadre.id)
    assert_not access.writes?(@plain_team.id)
    assert_not access.writes?(nil)
    assert_equal [@cadre.id, @delegation.id, @inactive_cadre.id].sort, access.teams.pluck(:id).sort
  end

  test "a member of a plain team may not write to it, while a manager of a plain team may" do
    plain_member = person(:retired_ranger)
    PersonTeam.create!(person_id: plain_member.id, team_id: @plain_team.id)

    member_access = LeadershipLedger::Access.new(plain_member)
    assert_not member_access.any?
    assert_not member_access.writes?(@plain_team.id)
    assert_empty member_access.teams

    manager = person(:echelon_ranger)
    TeamManager.create!(person_id: manager.id, team_id: @plain_team.id)

    manager_access = LeadershipLedger::Access.new(manager)
    assert manager_access.any?
    assert manager_access.writes?(@plain_team.id)
    assert_not manager_access.writes?(@cadre.id)
    assert_not manager_access.writes?(nil)
    assert_equal [@plain_team.id], manager_access.teams.pluck(:id)
  end

  test "someone with no qualifying team or a nil person may write nothing" do
    nobody_access = LeadershipLedger::Access.new(person(:inactive_ranger))
    assert_not nobody_access.admin?
    assert_not nobody_access.any?
    assert_not nobody_access.writes?(@cadre.id)
    assert_not nobody_access.writes?(nil)
    assert_empty nobody_access.teams

    nil_access = LeadershipLedger::Access.new(nil)
    assert_not nil_access.admin?
    assert_not nil_access.any?
    assert_not nil_access.writes?(@cadre.id)
    assert_not nil_access.writes?(nil)
    assert_empty nil_access.teams
  end

  test "Access loads a non-Admin's writable teams in one query and zero for an Admin" do
    member = person(:retired_ranger)
    PersonTeam.create!(person_id: member.id, team_id: @cadre.id)
    # Warm the role cache so only Access's own SQL is counted.
    member.has_role?(Role::ADMIN)

    non_admin_queries = count_queries do
      access = LeadershipLedger::Access.new(member)
      access.writes?(@cadre.id)
      access.writes?(@plain_team.id)
      access.any?
    end
    assert_equal 1, non_admin_queries

    admin = person(:echelon_ranger)
    grant_role(admin, Role::ADMIN)
    admin.has_role?(Role::ADMIN)

    admin_queries = count_queries do
      access = LeadershipLedger::Access.new(admin)
      access.writes?(@cadre.id)
      access.writes?(nil)
      access.any?
    end
    assert_equal 0, admin_queries
  end

  # ==========================================================================
  # sections
  # ==========================================================================

  test "sections puts Council Cadre first, groups typed names case-insensitively and sorts the rest A to Z" do
    council = Team.create!(id: Team::COUNCIL_CADRE, title: "Zebra Council", type: Team::TYPE_CADRE, active: true)
    create_member!(team: @cadre, person: @ranger) # Mentor Cadre
    create_member!(team: council, person: @ranger) # id = Team::COUNCIL_CADRE
    create_member!(team: nil, team_name: "Alpha Legacy", person: @ranger)
    create_member!(team: nil, team_name: "alpha legacy", person: nil, handle: "Dusty")
    create_member!(team: @delegation, person: @ranger) # Khaki Delegation
    create_member!(year: 2025, team: @plain_team, person: @ranger) # another year

    sections = LeadershipLedger.sections(2026)

    assert_equal ["Zebra Council", "Alpha Legacy", "Khaki Delegation", "Mentor Cadre"], sections.map(&:title)
    assert_equal "ledger-team-#{Team::COUNCIL_CADRE}", sections[0].id
    assert_equal LeadershipLedger.section_id(nil, "Alpha Legacy"), sections[1].id
    assert_equal 2, sections[1].everyone.size
  end

  test "section_id distinguishes typed names with colliding slugs and non-Latin names, and folds case" do
    create_member!(team: nil, team_name: "Ops Team", person: @ranger)
    create_member!(team: nil, team_name: "Ops-Team", person: @other_ranger)

    sections = LeadershipLedger.sections(2026)

    assert_equal 2, sections.size
    assert_not_equal sections[0].id, sections[1].id
    assert_equal LeadershipLedger.section_id(nil, "Alpha Legacy"), LeadershipLedger.section_id(nil, "alpha legacy")

    jp_id = LeadershipLedger.section_id(nil, "日本")
    cn_id = LeadershipLedger.section_id(nil, "中国")
    assert_not_equal jp_id, cn_id
    assert_match(/\Aledger-name-[a-z0-9_-]+\z/, jp_id)
    assert_match(/\Aledger-name-[a-z0-9_-]+\z/, cn_id)
  end

  test "sections sorts members by name case-insensitively (callsigns and handles together), then start date, then id" do
    rejoined = create_member!(team: @cadre, person: nil, handle: "alpha", start_date: Date.new(2026, 5, 1))
    earlier = create_member!(team: @cadre, person: nil, handle: "Alpha", start_date: Date.new(2026, 1, 1),
                             end_date: Date.new(2026, 3, 1))
    ranger = create_member!(team: @cadre, person: @other_ranger, start_date: Date.new(2026, 1, 1)) # CustomGender
    zed = create_member!(team: @cadre, person: nil, handle: "zebra", start_date: Date.new(2026, 1, 1))

    section = LeadershipLedger.sections(2026).sole

    assert_equal [earlier.id, rejoined.id, ranger.id, zed.id], section.members.map(&:id)
  end

  test "section counts and ops_reps reflect open and ended rows" do
    rep = create_member!(team: @cadre, person: @ranger, role: LeadershipMember::ROLE_OPS_REP)
    create_member!(team: @cadre, person: @other_ranger, role: LeadershipMember::ROLE_MEMBER)
    create_member!(team: @cadre, person: @third_ranger, role: LeadershipMember::ROLE_OPS_REP,
                   end_date: Date.new(2026, 6, 1))

    section = LeadershipLedger.sections(2026).sole

    assert_equal 2, section.current_count
    assert_equal 1, section.former_count
    assert_equal [rep.id], section.ops_reps.map(&:id)
  end

  test "sections runs a fixed number of queries regardless of row count" do
    create_member!(team: @cadre, person: @ranger)
    create_member!(team: @delegation, person: @other_ranger)

    queries_for_two = count_queries { LeadershipLedger.sections(2026).each { |s| s.members.each(&:name) } }

    create_member!(team: @cadre, person: @third_ranger)
    create_member!(team: @plain_team, person: @ranger)
    create_member!(team: @inactive_cadre, person: @other_ranger)
    create_member!(team: nil, team_name: "Historic Ops", person: nil, handle: "Dusty")

    queries_for_six = count_queries { LeadershipLedger.sections(2026).each { |s| s.members.each(&:name) } }

    assert_equal queries_for_two, queries_for_six
  end

  # ==========================================================================
  # filter
  # ==========================================================================

  test "filter narrows by team, role, former, name, and combinations while keeping section counts unchanged" do
    rep = create_member!(team: @cadre, person: @ranger, role: LeadershipMember::ROLE_OPS_REP)
    admin_row = create_member!(team: @cadre, person: @other_ranger, role: LeadershipMember::ROLE_ADMIN)
    former_rep = create_member!(team: @cadre, person: @third_ranger, role: LeadershipMember::ROLE_OPS_REP,
                                end_date: Date.new(2026, 5, 1))
    handle_row = create_member!(team: @delegation, person: nil, handle: "Dusty Boots",
                                role: LeadershipMember::ROLE_EMERITUS)

    all_sections = LeadershipLedger.sections(2026)

    # Blank values do nothing.
    unchanged = LeadershipLedger.filter(all_sections, { team: "", role: nil, name: "   " })
    assert_equal 2, unchanged.size
    assert_equal 4, unchanged.sum { |s| s.members.size }

    # By team id (string keys work too).
    by_team = LeadershipLedger.filter(all_sections, { "team" => LeadershipLedger.section_id(@delegation.id, nil) })
    assert_equal [@delegation.title], by_team.map(&:title)

    # By each role: matches only open rows of that role, leaving ended rows out,
    # while counts and ops_reps stay whole-team.
    LeadershipMember::ROLES.each do |role|
      by_role = LeadershipLedger.filter(all_sections, { role: })
      matched_ids = by_role.flat_map(&:members).map(&:id)
      case role
      when LeadershipMember::ROLE_OPS_REP
        assert_equal [rep.id], matched_ids
        assert_equal 2, by_role.first.current_count
        assert_equal 1, by_role.first.former_count
        assert_equal [rep.id], by_role.first.ops_reps.map(&:id)
      when LeadershipMember::ROLE_ADMIN
        assert_equal [admin_row.id], matched_ids
      when LeadershipMember::ROLE_EMERITUS
        assert_equal [handle_row.id], matched_ids
      when LeadershipMember::ROLE_MEMBER
        assert_empty matched_ids
      end
    end

    # By former includes only ended rows.
    by_former = LeadershipLedger.filter(all_sections, { role: LeadershipLedger::FORMER })
    assert_equal [former_rep.id], by_former.flat_map(&:members).map(&:id)

    # By name (exact, case-insensitive, matches callsigns and handles; substrings do not match).
    by_handle = LeadershipLedger.filter(all_sections, { name: "DUSTY BOOTS" })
    assert_equal [handle_row.id], by_handle.flat_map(&:members).map(&:id)
    assert_empty LeadershipLedger.filter(all_sections, { name: "BOOTS" })

    # Combined filters drop emptied sections.
    combined = LeadershipLedger.filter(all_sections, {
      team: LeadershipLedger.section_id(@cadre.id, nil),
      role: LeadershipMember::ROLE_ADMIN,
      name: @other_ranger.callsign
    })
    assert_equal [admin_row.id], combined.flat_map(&:members).map(&:id)
  end

  test "names returns distinct member names sorted and deduplicated case-insensitively" do
    create_member!(team: @cadre, person: nil, handle: "Foxtrot")
    create_member!(team: @delegation, person: nil, handle: "fox")
    create_member!(team: @cadre, person: nil, handle: "Fox")
    create_member!(team: @delegation, person: @ranger)

    sections = LeadershipLedger.sections(2026)

    assert_equal [@ranger.callsign, "Fox", "Foxtrot"].sort_by(&:downcase), LeadershipLedger.names(sections)
  end

  # ==========================================================================
  # csv_rows
  # ==========================================================================

  test "csv_rows emits the header and formatted rows for active, inactive, typed, current and former entries" do
    @cadre.update!(branch: "Operations")
    @inactive_cadre.update!(branch: Team::BRANCH_NONE)

    create_member!(team: @cadre, person: @ranger, role: LeadershipMember::ROLE_OPS_REP,
                   join_date: Date.new(2020, 5, 1), start_date: Date.new(2026, 8, 1), end_date: nil,
                   year_round_contributor: true, notes: "Leads shifts")
    create_member!(team: @inactive_cadre, person: @other_ranger, role: LeadershipMember::ROLE_MEMBER,
                   start_date: Date.new(2026, 1, 1), end_date: Date.new(2026, 1, 11),
                   year_round_contributor: false, notes: nil)
    create_member!(team: nil, team_name: "Historic Ops", person: nil, handle: "Dusty",
                   role: LeadershipMember::ROLE_EMERITUS,
                   start_date: Date.new(2026, 8, 5), end_date: nil,
                   year_round_contributor: false, notes: "External advisor")

    rows = LeadershipLedger.csv_rows(LeadershipLedger.sections(2026))

    assert_equal LeadershipLedger::CSV_HEADINGS, rows[0]
    assert_equal ["Join Date", "Event Cycle Start", "End Date", "Left Mid-Cycle", "Event Cycle Days", "Tenure", "Tenure Days", "Tenure Estimated"],
                 rows[0][5..12]
    assert_equal 4, rows.size

    # Order: Historic Ops, Inactive Cadre, Mentor Cadre
    assert_equal [
      "", "Historic Ops", "Dusty", "no", "Consulting / Emeritus",
      "", "2026-08-05", "", "no", 10,
      "10y 9m 14d", (Date.new(2026, 8, 15) - LeadershipMember::TENURE_FALLBACK_START).to_i, "yes",
      "no", "no", "External advisor"
    ], rows[1]

    assert_equal [
      "", "Inactive Cadre (inactive)", @other_ranger.callsign, "yes", "Former Member",
      "", "2026-01-01", "2026-01-11", "yes", 10,
      "10y 2m 10d", (Date.new(2026, 1, 11) - LeadershipMember::TENURE_FALLBACK_START).to_i, "yes",
      "no", "yes", ""
    ], rows[2]

    assert_equal [
      "Operations", "Mentor Cadre", @ranger.callsign, "yes", "Ops Rep",
      "2020-05-01", "2026-08-01", "", "no", 14,
      "6y 3m 14d", (Date.new(2026, 8, 15) - Date.new(2020, 5, 1)).to_i, "no",
      "yes", "yes", "Leads shifts"
    ], rows[3]
  end

  test "csv_rows leaves Tenure, Tenure Days and Tenure Estimated blank when tenure_days is nil" do
    row = create_member!(year: 2025, team: @cadre, person: @ranger,
                         join_date: Date.new(2024, 11, 1), start_date: Date.new(2024, 11, 1),
                         end_date: Date.new(2025, 10, 31))
    row.update_columns(join_date: Date.new(2025, 12, 1))

    rows = LeadershipLedger.csv_rows(LeadershipLedger.sections(2025))

    assert_equal "2025-10-31", rows[1][7]
    assert_equal "no", rows[1][8]
    assert_equal "", rows[1][10]
    assert_equal "", rows[1][11]
    assert_equal "", rows[1][12]
  end

  test "csv_rows leaves End Date blank for an open prior-season row while capping Season Days at October 31" do
    create_member!(year: 2025, team: @cadre, person: @ranger,
                   start_date: Date.new(2024, 11, 1), end_date: nil)

    rows = LeadershipLedger.csv_rows(LeadershipLedger.sections(2025))

    assert_equal "", rows[1][7]
    assert_equal "no", rows[1][8]
    assert_equal 364, rows[1][9]
  end

  # ==========================================================================
  # roster
  # ==========================================================================

  test "roster lists each current person or handle once with sorted team titles, excluding ended rows" do
    create_member!(team: @cadre, person: @ranger) # Mentor Cadre
    create_member!(team: @delegation, person: @ranger) # Khaki Delegation
    create_member!(team: @plain_team, person: @ranger, end_date: Date.new(2026, 4, 1))
    create_member!(team: @cadre, person: @other_ranger, end_date: Date.new(2026, 5, 1)) # former only
    create_member!(team: @cadre, person: nil, handle: "Dusty")
    create_member!(team: nil, team_name: "Alpha Ops", person: nil, handle: "dusty")

    entries = LeadershipLedger.roster(2026)

    assert_equal ["Dusty", @ranger.callsign], entries.map { |e| e.member.name }
    assert_not entries[0].member.ranger?
    assert_equal ["Alpha Ops", "Mentor Cadre"], entries[0].teams
    assert entries[1].member.ranger?
    assert_equal ["Khaki Delegation", "Mentor Cadre"], entries[1].teams
  end

  # ==========================================================================
  # copy_from_previous_year
  # ==========================================================================

  test "copy_from_previous_year copies open rows, resets 40hrs, skips existing seats, audits, and is idempotent" do
    admin = person(:retired_ranger)
    grant_role(admin, Role::ADMIN)
    access = LeadershipLedger::Access.new(admin)

    # Open Ranger row to copy.
    create_member!(year: 2025, team: @cadre, person: @ranger, role: LeadershipMember::ROLE_OPS_REP,
                   join_date: Date.new(2020, 6, 15), start_date: Date.new(2024, 11, 1),
                   year_round_contributor: true, notes: "Keep me")
    # Open handle row on a typed team name to copy.
    create_member!(year: 2025, team: nil, team_name: "Historic Ops", person: nil, handle: "Dusty",
                   email: "dusty@example.com", role: LeadershipMember::ROLE_EMERITUS,
                   start_date: Date.new(2023, 11, 1), year_round_contributor: true, notes: "Advisor")
    # Closed row in 2025 must not be copied.
    create_member!(year: 2025, team: @delegation, person: @other_ranger,
                   start_date: Date.new(2025, 1, 1), end_date: Date.new(2025, 9, 1))
    # Seat that already has an open row in 2026 must be skipped.
    create_member!(year: 2025, team: @plain_team, person: @ranger)
    create_member!(year: 2026, team: @plain_team, person: @ranger)
    # Seat that already has an ended row in 2026 must also be skipped.
    create_member!(year: 2025, team: @cadre, person: @third_ranger)
    create_member!(year: 2026, team: @cadre, person: @third_ranger, end_date: Date.new(2026, 3, 1))

    ActionLog.delete_all

    first_copy = LeadershipLedger.copy_from_previous_year(2026, access)
    assert_equal 2, first_copy.copied
    assert_empty first_copy.failed_names

    second_copy = LeadershipLedger.copy_from_previous_year(2026, access)
    assert_equal 0, second_copy.copied
    assert_empty second_copy.failed_names

    copied_ranger = LeadershipMember.find_by!(year: 2026, team: @cadre, person: @ranger)
    assert_equal LeadershipMember::ROLE_OPS_REP, copied_ranger.role
    assert_equal Date.new(2020, 6, 15), copied_ranger.join_date
    assert_equal Date.new(2025, 11, 1), copied_ranger.start_date
    assert_nil copied_ranger.end_date
    assert_equal false, copied_ranger.year_round_contributor
    assert_equal "Keep me", copied_ranger.notes

    copied_handle = LeadershipMember.find_by!(year: 2026, team_name: "Historic Ops", handle: "Dusty")
    assert_equal "dusty@example.com", copied_handle.email
    assert_equal LeadershipMember::ROLE_EMERITUS, copied_handle.role
    assert_nil copied_handle.join_date
    assert_equal Date.new(2025, 11, 1), copied_handle.start_date
    assert_equal false, copied_handle.year_round_contributor
    assert_equal "Advisor", copied_handle.notes

    assert_not LeadershipMember.exists?(year: 2026, team: @delegation, person: @other_ranger)
    assert_equal 1, LeadershipMember.where(year: 2026, team: @plain_team, person: @ranger).count
    assert_equal 1, LeadershipMember.where(year: 2026, team: @cadre, person: @third_ranger).count

    logs = ActionLog.where(event: "leadership-member-create").order(:id).to_a
    assert_equal 2, logs.size
    assert_equal ["Copied from the 2025 ledger."] * 2, logs.map(&:message)
  end

  test "copy_from_previous_year for a non-Admin copies only writable teams and never typed team names" do
    editor = person(:retired_ranger)
    PersonTeam.create!(person_id: editor.id, team_id: @cadre.id)
    access = LeadershipLedger::Access.new(editor)

    create_member!(year: 2025, team: @cadre, person: @ranger)
    create_member!(year: 2025, team: @delegation, person: @other_ranger)
    create_member!(year: 2025, team: nil, team_name: "Historic Ops", person: nil, handle: "Dusty")

    result = LeadershipLedger.copy_from_previous_year(2026, access)
    assert_equal 1, result.copied
    assert_empty result.failed_names
    assert LeadershipMember.exists?(year: 2026, team: @cadre, person: @ranger)
    assert_not LeadershipMember.exists?(year: 2026, team: @delegation, person: @other_ranger)
    assert_not LeadershipMember.exists?(year: 2026, team_name: "Historic Ops")
  end

  test "copy_from_previous_year skips rows that fail validation without raising and reports their names" do
    admin = person(:retired_ranger)
    grant_role(admin, Role::ADMIN)
    access = LeadershipLedger::Access.new(admin)

    invalid_row = create_member!(year: 2025, team: @cadre, person: @ranger)
    invalid_row.update_columns(notes: "x" * (LeadershipMember::NOTES_LIMIT + 10))
    create_member!(year: 2025, team: @delegation, person: @other_ranger)

    result = LeadershipLedger.copy_from_previous_year(2026, access)
    assert_equal 1, result.copied
    assert_equal [@ranger.callsign], result.failed_names
    assert_not LeadershipMember.exists?(year: 2026, team: @cadre, person: @ranger)
    assert LeadershipMember.exists?(year: 2026, team: @delegation, person: @other_ranger)
  end

  # ==========================================================================
  # years
  # ==========================================================================

  test "years returns recorded years plus the current year, newest first" do
    assert_equal [2026], LeadershipLedger.years

    create_member!(year: 2022, start_date: Date.new(2022, 1, 1))
    create_member!(year: 2025, start_date: Date.new(2025, 1, 1))
    create_member!(year: 2026, start_date: Date.new(2026, 1, 1))

    assert_equal [2026, 2025, 2022], LeadershipLedger.years
  end

  # ==========================================================================
  # team_members & year_cycle
  # ==========================================================================

  test "team_members returns a team's current members sorted by callsign, or empty for blank" do
    assert_empty LeadershipLedger.team_members(nil)
    assert_empty LeadershipLedger.team_members("")

    PersonTeam.where(team_id: @cadre.id).delete_all
    PersonTeam.create!(person_id: @ranger.id, team_id: @cadre.id) # TestRanger
    PersonTeam.create!(person_id: @other_ranger.id, team_id: @cadre.id) # CustomGender

    members = LeadershipLedger.team_members(@cadre.id)
    assert_equal [@other_ranger.id, @ranger.id], members.map(&:id)
    assert_equal [@other_ranger.callsign, @ranger.callsign], members.map(&:callsign)
  end

  test "year_cycle returns November 1 of the prior year through the Sunday 8 days before Labor Day" do
    assert_equal 8, LeadershipLedger::LOOKUP_LIMIT
    assert_equal [Date.new(2025, 11, 1), Date.new(2026, 8, 30)], LeadershipLedger.year_cycle(2026)
    assert_equal [Date.new(1991, 11, 1), Date.new(1992, 8, 30)], LeadershipLedger.year_cycle(1992)

    assert_nil LeadershipLedger.year_cycle(1991)
    assert_nil LeadershipLedger.year_cycle(Current.year + 1)
    assert_nil LeadershipLedger.year_cycle("2026")
    assert_nil LeadershipLedger.year_cycle(nil)
  end

  test "years and year_cycle advance to the next season on November 1" do
    travel_to Time.zone.local(2026, 11, 15, 12, 0, 0) do
      assert_equal [2027], LeadershipLedger.years
      assert_equal [Date.new(2026, 11, 1), Date.new(2027, 8, 29)], LeadershipLedger.year_cycle(2027)
      assert_nil LeadershipLedger.year_cycle(2028)
    end
  end

  private

  def create_member!(**attrs)
    year = attrs.fetch(:year, 2026)
    defaults = {
      person: @ranger,
      team: @cadre,
      year:,
      role: LeadershipMember::ROLE_MEMBER,
      start_date: year.is_a?(Integer) ? Date.new(year, 1, 1) : Date.new(2026, 1, 1),
      end_date: nil,
      year_round_contributor: false
    }
    LeadershipMember.create!(defaults.merge(attrs))
  end

  def count_queries(&)
    count = 0
    callback = lambda do |*, payload|
      next if payload[:name].in?(%w[SCHEMA TRANSACTION]) || payload[:cached]

      count += 1
    end
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record", &)
    count
  end
end
