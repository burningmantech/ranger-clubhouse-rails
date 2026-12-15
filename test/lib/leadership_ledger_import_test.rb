# frozen_string_literal: true

require "test_helper"
require "rake"
require "tempfile"
require "zip"

class LeadershipLedgerImportTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers
  include PersonTestFactory

  setup do
    travel_to Time.zone.local(2026, 8, 15, 12, 0, 0)
    Current.reset
    Current.groundhog_day_time = nil
    Current.person = nil

    @ranger = person(:active_ranger)
    @other_ranger = person(:ranger_with_custom_gender)
    @mentor_cadre = teams(:mentor_cadre)
    @council = Team.create!(id: Team::COUNCIL_CADRE, title: "Council", type: Team::TYPE_CADRE, active: true)
    @hq_window = Team.create!(title: "HQ Window Cadre", type: Team::TYPE_CADRE, active: true)
    @ombuds = Team.create!(title: "Ombuds", type: Team::TYPE_TEAM, active: true)
  end

  teardown do
    Current.groundhog_day_time = nil
    Current.person = nil
    Current.reset
    travel_back
  end

  test "reader returns sheet names in order, resolves shared strings and numeric dates, blanks formulas, and rejects non-zip files" do
    with_workbook(
      "2025" => [
        ["Team", "Handle", "Start Date", "End Date"],
        ["Mentor", "Tinsel", Date.new(2024, 11, 1), [:formula, "TODAY()", 46_000]],
        ["Mentor", "Marmot", Date.new(2025, 1, 15), [:shared_formula, 46_000]]
      ],
      "Roster" => [["Handle"], ["Tinsel"]]
    ) do |path|
      sheets = LeadershipLedgerImport.read_workbook(path)

      assert_equal %w[2025 Roster], sheets.map(&:name)
      assert_equal [
        [1, { 0 => "Team", 1 => "Handle", 2 => "Start Date", 3 => "End Date" }],
        [2, { 0 => "Mentor", 1 => "Tinsel", 2 => "45597" }],
        [3, { 0 => "Mentor", 1 => "Marmot", 2 => "45672" }]
      ], sheets[0].rows
      assert_equal Date.new(2024, 11, 1), LeadershipLedgerImport.parse_date(sheets[0].rows[1][1][2])
    end

    Tempfile.create(["not-a-zip", ".xlsx"]) do |file|
      file.write("this is plain text, not a zip archive")
      file.flush
      error = assert_raises(LeadershipLedgerImport::Error) { LeadershipLedgerImport.read_workbook(file.path) }
      assert_match(/zip/i, error.message)
    end
  end

  test "only four-digit year tabs are imported and other tabs are named as skipped" do
    with_workbook(
      "About" => [["Notes"], ["Explains the sheet"]],
      "Roster" => [["Handle"], [@ranger.callsign]],
      "-" => [["Helper"]],
      "2026" => [
        ["Team", "Handle"],
        ["Mentor", @ranger.callsign]
      ]
    ) do |path|
      report = LeadershipLedgerImport.new(path, commit: true).run

      assert_equal 1, LeadershipMember.count
      assert_includes report, "Tabs skipped: About, Roster, -"
    end
  end

  test "supports all three historical column layouts and counts rows without a handle" do
    with_workbook(
      "2022" => [
        ["Team", "Handle", "Ops Main?", "Ops Backup?", "Notes"],
        ["Mentor", @ranger.callsign, "Yes", "No", "Led meetings"]
      ],
      "2024" => [
        ["Branch", "Team", "Handle", "Org email", "2024?", "Role", "Year-\nRound?", "Photo Auth", "Notes"],
        ["Intake", "Mentor", @ranger.callsign, "ignored@example.com", "Yes", "Administrative", "Yes", "Yes", "Season 2024"]
      ],
      "2026" => [
        ["Ranger Leadership Ledger — current season"],
        ["Branch", "Team or Role", "Handle", "Group and Member Email", "Role", "Start Date", "End Date", "Days",
         "40hrs Year-round", "Cadre Directory?", "Notes"],
        ["Intake", "Mentor", nil, "mentor-group@example.com", nil, nil, nil, nil, nil, "yes", nil],
        ["Intake", "Mentor", @ranger.callsign, "member@example.com", "Ops Rep", Date.new(2025, 11, 1),
         [:formula, "TODAY()", 46_249], 287, "Yes", "yes", "Current rep"]
      ]
    ) do |path|
      report = LeadershipLedgerImport.new(path, commit: true).run

      row_2022 = LeadershipMember.find_by!(year: 2022, person: @ranger, team: @mentor_cadre)
      assert_equal LeadershipMember::ROLE_OPS_REP, row_2022.role
      assert_equal false, row_2022.year_round_contributor
      assert_equal "Led meetings", row_2022.notes

      row_2024 = LeadershipMember.find_by!(year: 2024, person: @ranger, team: @mentor_cadre)
      assert_equal LeadershipMember::ROLE_ADMIN, row_2024.role
      assert_equal true, row_2024.year_round_contributor
      assert_equal "Season 2024", row_2024.notes

      row_2026 = LeadershipMember.find_by!(year: 2026, person: @ranger, team: @mentor_cadre)
      assert_equal LeadershipMember::ROLE_OPS_REP, row_2026.role
      assert_equal true, row_2026.year_round_contributor
      assert_equal "Current rep", row_2026.notes
      assert_nil row_2026.end_date

      assert_includes report, "2026: 1 read, 1 imported, 0 already in the ledger, 0 skipped, 1 rows without a handle"
    end
  end

  test "resolves known callsigns including spacing/punctuation fallback ignoring email, and keeps handle and email when unmatched" do
    hyphenated = create_person("Fire-Fly", email: "firefly@example.com")

    with_workbook(
      "2026" => [
        ["Team", "Handle", "Org email"],
        ["Mentor", @ranger.callsign, "ranger-sheet@example.com"],
        ["Mentor", "fire fly", "fallback-sheet@example.com"],
        ["Mentor", "Morgan Tate", "morgan-tate@example.com"]
      ]
    ) do |path|
      report = LeadershipLedgerImport.new(path, commit: true).run

      exact = LeadershipMember.find_by!(year: 2026, person: @ranger)
      assert_nil exact.handle
      assert_nil exact.email

      fallback = LeadershipMember.find_by!(year: 2026, person: hyphenated)
      assert_nil fallback.handle
      assert_nil fallback.email

      unmatched = LeadershipMember.find_by!(year: 2026, handle: "Morgan Tate")
      assert_nil unmatched.person_id
      assert_equal "morgan-tate@example.com", unmatched.email

      assert_includes report, "Morgan Tate (2026; email found)"
    end
  end

  test "resolves teams by Council branch, TEAM_TITLES alias, exact title, unknown name, and absent alias target" do
    with_workbook(
      "2026" => [
        ["Branch", "Team or Role", "Handle"],
        ["Council", "Dept. Manager", @ranger.callsign],
        ["Operations", "HQ Echelon", @ranger.callsign],
        ["Personnel", "Ombuds", @ranger.callsign],
        ["Ops Team", "Ops Team", @ranger.callsign],
        ["Operations", "Burn Safety", @ranger.callsign]
      ]
    ) do |path|
      report = LeadershipLedgerImport.new(path, commit: true).run

      council_row = LeadershipMember.find_by!(year: 2026, person: @ranger, team: @council)
      assert_nil council_row.notes

      assert LeadershipMember.exists?(year: 2026, person: @ranger, team: @hq_window)
      assert LeadershipMember.exists?(year: 2026, person: @ranger, team: @ombuds)
      assert LeadershipMember.exists?(year: 2026, person: @ranger, team_id: nil, team_name: "Ops Team")
      # "Burn Safety" maps to "Burn Safety Cadre", which does not exist in fixtures -> folds to canonical typed team_name.
      assert LeadershipMember.exists?(year: 2026, person: @ranger, team_id: nil, team_name: "Burn Safety Cadre")

      assert_includes report, "Council (by branch) -> Council (id #{Team::COUNCIL_CADRE}) (1 row)"
      assert_includes report, "HQ Echelon -> HQ Window Cadre (id #{@hq_window.id}) (1 row)"
      assert_includes report, "Burn Safety -> typed name (1 row)"
    end
  end

  test "maps roles for both Role column and flag columns" do
    with_workbook(
      "2025" => [
        ["Team", "Handle", "Ops Main?", "Ops Backup?", "Consulting / Emeritus"],
        ["Mentor", "BothYes", "Yes", "No", "Yes"],
        ["Mentor", "EmeritusOnly", "No", "Yes", "Yes"],
        ["Mentor", "BackupOnly", "No", "Yes", "No"]
      ],
      "2026" => [
        ["Team", "Handle", "Role", "End Date"],
        ["Mentor", "RepHandle", "Ops Rep", nil],
        ["Mentor", "EmHandle", "Consulting / Emeritus", nil],
        ["Mentor", "AdminHandle", "Administrative", nil],
        ["Mentor", "FormerHandle", "Former Member", Date.new(2026, 5, 1)],
        ["Mentor", "NonRangerHandle", "non-Ranger Member", nil],
        ["Mentor", "BackupHandle", "Ops Backup", nil],
        ["Mentor", "MascotHandle", "Mascot", nil]
      ]
    ) do |path|
      LeadershipLedgerImport.new(path, commit: true).run

      assert_equal LeadershipMember::ROLE_OPS_REP, LeadershipMember.find_by!(year: 2025, handle: "BothYes").role
      assert_equal LeadershipMember::ROLE_EMERITUS, LeadershipMember.find_by!(year: 2025, handle: "EmeritusOnly").role
      assert_equal LeadershipMember::ROLE_MEMBER, LeadershipMember.find_by!(year: 2025, handle: "BackupOnly").role

      assert_equal LeadershipMember::ROLE_OPS_REP, LeadershipMember.find_by!(year: 2026, handle: "RepHandle").role
      assert_equal LeadershipMember::ROLE_EMERITUS, LeadershipMember.find_by!(year: 2026, handle: "EmHandle").role
      assert_equal LeadershipMember::ROLE_ADMIN, LeadershipMember.find_by!(year: 2026, handle: "AdminHandle").role
      assert_equal LeadershipMember::ROLE_MEMBER, LeadershipMember.find_by!(year: 2026, handle: "FormerHandle").role
      assert_equal LeadershipMember::ROLE_MEMBER, LeadershipMember.find_by!(year: 2026, handle: "NonRangerHandle").role
      assert_equal LeadershipMember::ROLE_MEMBER, LeadershipMember.find_by!(year: 2026, handle: "BackupHandle").role
      assert_equal LeadershipMember::ROLE_MEMBER, LeadershipMember.find_by!(year: 2026, handle: "MascotHandle").role
    end
  end

  test "computes default starts, typed ends, formula blanks, inferred Oct 31, cascade to earlier open rows, and rejoins" do
    with_workbook(
      "2022" => [
        ["Team", "Handle"],
        ["Mentor", "StaysThenLeaves"],
        ["Mentor", "LeavesAndRejoins"]
      ],
      "2023" => [
        ["Team", "Handle", "Start Date", "End Date"],
        ["Mentor", "StaysThenLeaves", Date.new(2022, 11, 1), Date.new(2023, 6, 15)],
        ["Mentor", "LeavesAndRejoins", Date.new(2022, 11, 1), nil],
        ["Mentor", "LateStarter", Date.new(2023, 5, 1), nil]
      ],
      "2024" => [
        ["Team", "Handle", "Start Date", "End Date"],
        ["Mentor", "LateStarter", Date.new(2023, 1, 1), Date.new(2023, 3, 1)]
      ],
      "2025" => [
        ["Team", "Handle", "Start Date", "End Date"],
        ["Mentor", "LeavesAndRejoins", Date.new(2024, 11, 1), [:formula, "TODAY()", 46_000]]
      ],
      "2026" => [
        ["Team", "Handle", "Start Date", "End Date"],
        ["Mentor", "LeavesAndRejoins", Date.new(2024, 11, 1), [:formula, "TODAY()", 46_249]]
      ]
    ) do |path|
      report = LeadershipLedgerImport.new(path, commit: true).run

      # Default start Nov 1 of year - 1; typed end on 2023 copied back to 2022.
      stl_2022 = LeadershipMember.find_by!(year: 2022, handle: "StaysThenLeaves")
      stl_2023 = LeadershipMember.find_by!(year: 2023, handle: "StaysThenLeaves")
      assert_equal Date.new(2021, 11, 1), stl_2022.start_date
      assert_equal Date.new(2023, 6, 15), stl_2022.end_date
      assert_equal Date.new(2023, 6, 15), stl_2023.end_date

      # Missing in 2024 -> inferred 2023-10-31 on 2023, copied back to 2022; rejoined in 2025/2026 stays open.
      lar_2022 = LeadershipMember.find_by!(year: 2022, handle: "LeavesAndRejoins")
      lar_2023 = LeadershipMember.find_by!(year: 2023, handle: "LeavesAndRejoins")
      lar_2025 = LeadershipMember.find_by!(year: 2025, handle: "LeavesAndRejoins")
      lar_2026 = LeadershipMember.find_by!(year: 2026, handle: "LeavesAndRejoins")
      assert_equal Date.new(2023, 10, 31), lar_2022.end_date
      assert_equal Date.new(2023, 10, 31), lar_2023.end_date
      assert_nil lar_2025.end_date
      assert_nil lar_2026.end_date

      # Earlier row starting AFTER the later row's end date is NOT closed.
      late_2023 = LeadershipMember.find_by!(year: 2023, handle: "LateStarter")
      late_2024 = LeadershipMember.find_by!(year: 2024, handle: "LateStarter")
      assert_nil late_2023.end_date
      assert_equal Date.new(2023, 3, 1), late_2024.end_date

      # Typed: StaysThenLeaves 2023 + LateStarter 2024 (2).
      # Inferred: LeavesAndRejoins 2023 (1).
      # Copied: StaysThenLeaves 2022 + LeavesAndRejoins 2022 (2).
      assert_includes report, "End dates: 2 typed in sheet, 1 inferred (Oct 31), 2 copied to earlier rows"
    end
  end

  test "dry run saves nothing, commit saves with audit reason, and a second commit run adds nothing" do
    with_workbook(
      "2026" => [
        ["Team", "Handle", "Start Date"],
        ["Mentor", @ranger.callsign, Date.new(2025, 11, 1)],
        ["Mentor", "Morgan Tate", Date.new(2025, 11, 1)]
      ]
    ) do |path|
      ActionLog.delete_all

      dry_report = LeadershipLedgerImport.new(path, commit: false).run
      assert_equal 0, LeadershipMember.count
      assert_includes dry_report, "DRY RUN"
      assert_includes dry_report, "run again with COMMIT=1 to save"
      assert_includes dry_report, "2026: 2 read, 2 would be imported, 0 already in the ledger, 0 skipped, 0 rows without a handle"

      commit_report = LeadershipLedgerImport.new(path, commit: true).run
      assert_equal 2, LeadershipMember.count
      assert commit_report.start_with?("SAVED")
      assert_includes commit_report, "2026: 2 read, 2 imported, 0 already in the ledger, 0 skipped, 0 rows without a handle"

      logs = ActionLog.where(event: "leadership-member-create").to_a
      assert_equal 2, logs.size
      assert_equal [LeadershipLedgerImport::AUDIT_REASON] * 2, logs.map(&:message)
      assert_equal [nil, nil], logs.map(&:person_id)

      rerun_report = LeadershipLedgerImport.new(path, commit: true).run
      assert_equal 2, LeadershipMember.count
      assert_includes rerun_report, "2026: 2 read, 0 imported, 2 already in the ledger, 0 skipped, 0 rows without a handle"
    end
  end

  test "skips invalid rows with row numbers while saving valid ones, and skips a future-year tab" do
    with_workbook(
      "2026" => [
        ["Team", "Handle", "Start Date", "End Date"],
        ["Mentor", @ranger.callsign, Date.new(2026, 6, 1), Date.new(2026, 1, 1)],
        ["Mentor", @other_ranger.callsign, Date.new(2026, 1, 1), nil],
        ["Mentor", "BadDateHandle", "not-a-date", nil]
      ],
      "2027" => [
        ["Team", "Handle", "Start Date"],
        ["Mentor", @ranger.callsign, Date.new(2025, 11, 1)],
        ["Mentor", @other_ranger.callsign, Date.new(2025, 11, 1)]
      ]
    ) do |path|
      report = LeadershipLedgerImport.new(path, commit: true).run

      assert_equal 1, LeadershipMember.count
      assert LeadershipMember.exists?(year: 2026, person: @other_ranger, team: @mentor_cadre)
      assert_includes report, "2026: 3 read, 1 imported, 0 already in the ledger, 2 skipped, 0 rows without a handle"
      assert_includes report, "The end date must be on or after the event cycle start. (row 2)"
      assert_includes report, "The start date is not a date we could read. (row 4)"
      assert_includes report, "2027: 2 rows: The year must be between 1992 and 2026. (rows 2-3)"
    end
  end

  test "report never contains any email address" do
    with_workbook(
      "2026" => [
        ["Team", "Handle", "Group and Member Email"],
        ["Mentor", nil, "secret-group@example.com"],
        ["Mentor", @ranger.callsign, "secret-ranger@example.com"],
        ["Mentor", "Morgan Tate", "secret-outside@example.com"]
      ]
    ) do |path|
      report = LeadershipLedgerImport.new(path, commit: false).run

      assert_not_includes report, "secret-group@example.com"
      assert_not_includes report, "secret-ranger@example.com"
      assert_not_includes report, "secret-outside@example.com"
      assert_not_includes report, "@"
    end
  end

  test "rake task aborts cleanly when no file is given" do
    task = load_leadership_import_task
    task.reenable

    old_file = ENV["FILE"]
    old_stderr = $stderr
    begin
      ENV.delete("FILE")
      stderr = StringIO.new
      $stderr = stderr

      exit_error = assert_raises(SystemExit) { task.invoke }
      assert_not exit_error.success?
      assert_match(/leadership:import/, stderr.string)
    ensure
      $stderr = old_stderr
      old_file ? ENV["FILE"] = old_file : ENV.delete("FILE")
    end
  end

  test "re-run matches existing rows on year, person and team even when end_date changed" do
    with_workbook(
      "2025" => [
        ["Team", "Handle", "Start Date"],
        ["Mentor", @ranger.callsign, Date.new(2024, 11, 1)],
        ["Mentor", "Morgan Tate", Date.new(2024, 11, 1)]
      ]
    ) do |path|
      LeadershipLedgerImport.new(path, commit: true).run
      assert_equal 2, LeadershipMember.count

      LeadershipMember.find_by!(year: 2025, person: @ranger).update!(end_date: Date.new(2025, 6, 1))
      LeadershipMember.find_by!(year: 2025, handle: "Morgan Tate").update!(end_date: Date.new(2025, 7, 1))

      rerun_report = LeadershipLedgerImport.new(path, commit: true).run

      assert_equal 2, LeadershipMember.count
      assert_includes rerun_report, "2025: 2 read, 0 imported, 2 already in the ledger, 0 skipped, 0 rows without a handle"
    end
  end

  test "skips rows marked not confirmed in Confirmed 20xx or 20xx? columns and excludes them from inference" do
    with_workbook(
      "2021" => [
        ["Team", "Handle", "Confirmed 2021"],
        ["Mentor", "Unconfirmed2021", " no "],
        ["Mentor", "ConfirmedYes", "Yes"],
        ["Mentor", "ConfirmedBlank", nil]
      ],
      "2024" => [
        ["Team", "Handle", "2024?"],
        ["Mentor", @ranger.callsign, "Yes"],
        ["Mentor", "StaysMaybe", "maybe"]
      ],
      "2025" => [
        ["Team", "Handle", "2025?"],
        ["Mentor", @ranger.callsign, "NO"],
        ["Mentor", "StaysMaybe", "Yes"]
      ]
    ) do |path|
      report = LeadershipLedgerImport.new(path, commit: true).run

      assert_not LeadershipMember.exists?(year: 2021, handle: "Unconfirmed2021")
      assert LeadershipMember.exists?(year: 2021, handle: "ConfirmedYes")
      assert LeadershipMember.exists?(year: 2021, handle: "ConfirmedBlank")
      assert_not LeadershipMember.exists?(year: 2025, person: @ranger)

      # Marked "NO" on 2025 does not count as present on 2025 -> 2024 inferred closed Oct 31.
      row_2024 = LeadershipMember.find_by!(year: 2024, person: @ranger)
      assert_equal Date.new(2024, 10, 31), row_2024.end_date
      assert_nil LeadershipMember.find_by!(year: 2024, handle: "StaysMaybe").end_date

      assert_includes report, "2021 row 2: marked not confirmed."
      assert_includes report, "2025 row 2: marked not confirmed."
    end
  end

  test "Former Member role keeps typed end date, closes October 31 without one, and leaves open if start is after October 31" do
    with_workbook(
      "2025" => [
        ["Team", "Handle", "Role", "Start Date", "End Date"],
        ["Mentor", "TypedFormer", "Former Member", Date.new(2024, 11, 1), Date.new(2025, 5, 10)],
        ["Mentor", "FormulaFormer", "former member", Date.new(2024, 11, 1), [:formula, "TODAY()", 46_000]],
        ["Mentor", "LateFormer", "Former Member", Date.new(2025, 11, 15), nil]
      ],
      "2026" => [
        ["Team", "Handle", "Role", "Start Date", "End Date"],
        ["Mentor", "FormulaFormer", "Member", Date.new(2025, 11, 1), [:formula, "TODAY()", 46_249]]
      ]
    ) do |path|
      report = LeadershipLedgerImport.new(path, commit: true).run

      typed = LeadershipMember.find_by!(year: 2025, handle: "TypedFormer")
      assert_equal LeadershipMember::ROLE_MEMBER, typed.role
      assert_equal Date.new(2025, 5, 10), typed.end_date

      # Closed Oct 31 of 2025 even though FormulaFormer appears on the 2026 tab.
      formula_row = LeadershipMember.find_by!(year: 2025, handle: "FormulaFormer")
      assert_equal LeadershipMember::ROLE_MEMBER, formula_row.role
      assert_equal Date.new(2025, 10, 31), formula_row.end_date

      # Start date after Oct 31 -> left open in inference, then skipped by model validation.
      assert_not LeadershipMember.exists?(year: 2025, handle: "LateFormer")

      assert_includes report, "Former members without an end date (closed October 31; enter the real date in the ledger):"
      assert_not_includes report, "2025 row 2"
      assert_includes report, "  2025 row 3"
      assert_includes report, "  2025 row 4"
      assert_includes report, "2025 row 4: left open, the inferred end date is before the start date."
      assert_includes report, "The event cycle start must be on or before October 31, 2025, the last day of the 2025 event cycle. (row 4)"
    end
  end

  test "aliases whose target team is absent fold into one canonical typed team_name" do
    with_workbook(
      "2026" => [
        ["Team", "Handle"],
        ["Field Echelon", @ranger.callsign],
        ["Echelon Field", @other_ranger.callsign]
      ]
    ) do |path|
      LeadershipLedgerImport.new(path, commit: true).run

      r1 = LeadershipMember.find_by!(year: 2026, person: @ranger)
      r2 = LeadershipMember.find_by!(year: 2026, person: @other_ranger)
      assert_nil r1.team_id
      assert_nil r2.team_id
      assert_equal "Field Support Cadre", r1.team_name
      assert_equal "Field Support Cadre", r2.team_name
    end
  end

  test "leaves rows open and reports when a copied end date is before start_date, while skipping invalid starts and typed ends" do
    with_workbook(
      "2024" => [
        ["Team", "Handle", "Start Date", "End Date"],
        ["Mentor", "InferredTooEarly", Date.new(2024, 11, 15), nil],
        ["Mentor", "CopiedTooEarly", Date.new(2024, 6, 1), nil],
        ["Mentor", "TypedTooEarly", Date.new(2024, 6, 1), Date.new(2024, 2, 1)]
      ],
      "2025" => [
        ["Team", "Handle", "Start Date", "End Date"],
        ["Mentor", "CopiedTooEarly", Date.new(2024, 1, 1), Date.new(2024, 3, 1)]
      ]
    ) do |path|
      report = LeadershipLedgerImport.new(path, commit: true).run

      assert_not LeadershipMember.exists?(year: 2024, handle: "InferredTooEarly")
      assert_nil LeadershipMember.find_by!(year: 2024, handle: "CopiedTooEarly").end_date
      assert_not LeadershipMember.exists?(year: 2024, handle: "TypedTooEarly")

      assert_includes report, "2024 row 2: left open, the inferred end date is before the start date."
      assert_includes report, "2024 row 3: left open, the inferred end date is before the start date."
      assert_includes report, "The event cycle start must be on or before October 31, 2024, the last day of the 2024 event cycle. (row 2)"
      assert_includes report, "The end date must be on or after the event cycle start. (row 4)"
    end
  end

  test "gap in year tabs compares with the next tab present and reports the gap" do
    with_workbook(
      "2018" => [
        ["Team", "Handle"],
        ["Mentor", "LeftDuringGap"],
        ["Mentor", "StillAround"]
      ],
      "2020" => [
        ["Team", "Handle"],
        ["Mentor", "StillAround"]
      ]
    ) do |path|
      report = LeadershipLedgerImport.new(path, commit: true).run

      assert_equal Date.new(2018, 10, 31), LeadershipMember.find_by!(year: 2018, handle: "LeftDuringGap").end_date
      assert_nil LeadershipMember.find_by!(year: 2018, handle: "StillAround").end_date
      assert_nil LeadershipMember.find_by!(year: 2020, handle: "StillAround").end_date
      assert_includes report, "No tab for 2019: 2018 was compared with 2020."
    end
  end

  test "imports current-season tab from November 1 and leaves Former Member without typed date open while season has not ended" do
    travel_to Time.zone.local(2026, 11, 15, 12, 0, 0) do
      with_workbook(
        "2027" => [
          ["Team", "Handle", "Role", "Start Date", "End Date"],
          ["Mentor", @ranger.callsign, "Member", Date.new(2026, 11, 1), nil],
          ["Mentor", "LeftEarly", "Former Member", Date.new(2026, 11, 1), [:formula, "TODAY()", 46_341]]
        ]
      ) do |path|
        report = LeadershipLedgerImport.new(path, commit: true).run

        assert LeadershipMember.exists?(year: 2027, person: @ranger, team: @mentor_cadre)
        former_row = LeadershipMember.find_by!(year: 2027, handle: "LeftEarly", team: @mentor_cadre)
        assert_equal LeadershipMember::ROLE_MEMBER, former_row.role
        assert_nil former_row.end_date

        assert_includes report, "2027: 2 read, 2 imported, 0 already in the ledger, 0 skipped, 0 rows without a handle"
        assert_includes report, "2027 row 3: left open, the event cycle has not ended."
      end
    end
  end

  test "rake task accepts FILE= with a comma in the path and documents FILE= for comma paths" do
    task = load_leadership_import_task
    assert_match(/FILE=/, task.comment)
    assert_match(/comma/i, task.comment)

    with_workbook("2026" => [["Team", "Handle"], ["Mentor", @ranger.callsign]]) do |source_path|
      Dir.mktmpdir do |dir|
        comma_path = File.join(dir, "leadership, 2026.xlsx")
        FileUtils.cp(source_path, comma_path)

        task.reenable
        old_file = ENV["FILE"]
        old_commit = ENV["COMMIT"]
        old_stdout = $stdout
        stdout = StringIO.new
        begin
          ENV["FILE"] = comma_path
          ENV.delete("COMMIT")
          $stdout = stdout
          task.invoke
        ensure
          $stdout = old_stdout
          old_file ? ENV["FILE"] = old_file : ENV.delete("FILE")
          old_commit ? ENV["COMMIT"] = old_commit : ENV.delete("COMMIT")
        end

        assert_includes stdout.string, "DRY RUN"
        assert_includes stdout.string, "2026: 1 read, 1 would be imported"
      end
    end
  end

  test "earliest-tab default start leaves join_date blank while typed starts, later-tab defaults, and team log populate it" do
    PersonTeamLog.create!(person: @other_ranger, team: @mentor_cadre, joined_on: Date.new(2020, 4, 15))

    with_workbook(
      "2023" => [
        ["Team", "Handle"],
        ["Mentor", @ranger.callsign],
        ["Mentor", @other_ranger.callsign],
        ["Mentor", "Morgan Tate"]
      ],
      "2024" => [
        ["Team", "Handle", "Start Date"],
        ["Mentor", @ranger.callsign, nil],
        ["Mentor", @other_ranger.callsign, nil],
        ["Mentor", "Morgan Tate", Date.new(2022, 5, 10)],
        ["Mentor", "JoinedLater", nil]
      ],
      "2025" => [
        ["Team", "Handle", "Start Date"],
        ["Mentor", @ranger.callsign, Date.new(2024, 11, 1)],
        ["Mentor", @other_ranger.callsign, Date.new(2024, 11, 1)],
        ["Mentor", "Morgan Tate", Date.new(2024, 11, 1)],
        ["Mentor", "JoinedLater", Date.new(2024, 11, 1)]
      ]
    ) do |path|
      report = LeadershipLedgerImport.new(path, commit: true).run

      # @ranger's earliest row was a defaulted start on the first tab (2023) with no earlier
      # typed start or team log, so all three rows stay blank and the seat is counted.
      [2023, 2024, 2025].each do |year|
        assert_nil LeadershipMember.find_by!(year:, person: @ranger, team: @mentor_cadre).join_date
        assert_equal Date.new(2020, 4, 15), LeadershipMember.find_by!(year:, person: @other_ranger, team: @mentor_cadre).join_date
        assert_equal Date.new(2022, 5, 10), LeadershipMember.find_by!(year:, handle: "Morgan Tate", team: @mentor_cadre).join_date
      end

      # JoinedLater first appeared on a later tab (2024) with a defaulted start -> 2023-11-01 counts.
      [2024, 2025].each do |year|
        assert_equal Date.new(2023, 11, 1), LeadershipMember.find_by!(year:, handle: "JoinedLater", team: @mentor_cadre).join_date
      end

      assert_includes report, "1 seat left without a join date (only the first tab's default start)"
    end
  end

  test "first-tab-only defaulted start leaves join_date blank, reports the seat count, and re-run keeps it blank" do
    with_workbook(
      "2023" => [
        ["Team", "Handle"],
        ["Mentor", @ranger.callsign]
      ]
    ) do |path|
      report = LeadershipLedgerImport.new(path, commit: true).run
      row = LeadershipMember.find_by!(year: 2023, person: @ranger, team: @mentor_cadre)
      assert_nil row.join_date
      assert_includes report, "1 seat left without a join date (only the first tab's default start)"

      rerun_report = LeadershipLedgerImport.new(path, commit: true).run
      assert_nil row.reload.join_date
      assert_not_includes rerun_report, "join date filled"
    end
  end

  test "start_date after October 31 of the tab year is skipped and reported rather than raising" do
    with_workbook(
      "2025" => [
        ["Team", "Handle", "Start Date"],
        ["Mentor", @ranger.callsign, Date.new(2025, 11, 15)]
      ]
    ) do |path|
      report = LeadershipLedgerImport.new(path, commit: true).run

      assert_equal 0, LeadershipMember.count
      assert_includes report, "The event cycle start must be on or before October 31, 2025, the last day of the 2025 event cycle. (row 2)"
    end
  end

  test "re-run skips filling join_date on an existing invalid row without crashing and reports it" do
    PersonTeamLog.create!(person: @ranger, team: @mentor_cadre, joined_on: Date.new(2021, 5, 1))
    broken = LeadershipMember.create!(
      year: 2025, person: @ranger, team: @mentor_cadre,
      role: LeadershipMember::ROLE_MEMBER, join_date: nil,
      start_date: Date.new(2024, 11, 1)
    )
    broken.update_columns(notes: "x" * (LeadershipMember::NOTES_LIMIT + 10))

    with_workbook(
      "2025" => [
        ["Team", "Handle", "Start Date"],
        ["Mentor", @ranger.callsign, Date.new(2024, 11, 1)]
      ]
    ) do |path|
      report = LeadershipLedgerImport.new(path, commit: true).run

      assert_nil broken.reload.join_date
      assert_includes report, "1 existing rows not filled (invalid)"
      assert_includes report, "Join dates not filled (existing row does not pass validation):"
      assert_includes report, "2025: 1 row:"
    end
  end

  test "person_team_log earlier than sheet wins across all rows, and later log loses to sheet" do
    PersonTeamLog.create!(person: @ranger, team: @mentor_cadre, joined_on: Date.new(2020, 4, 15))
    PersonTeamLog.create!(person: @other_ranger, team: @mentor_cadre, joined_on: Date.new(2025, 2, 1))

    with_workbook(
      "2024" => [
        ["Team", "Handle", "Start Date"],
        ["Mentor", @ranger.callsign, Date.new(2023, 11, 1)],
        ["Mentor", @other_ranger.callsign, Date.new(2023, 11, 1)]
      ],
      "2025" => [
        ["Team", "Handle", "Start Date"],
        ["Mentor", @ranger.callsign, Date.new(2024, 11, 1)],
        ["Mentor", @other_ranger.callsign, Date.new(2024, 11, 1)]
      ]
    ) do |path|
      report = LeadershipLedgerImport.new(path, commit: true).run

      [2024, 2025].each do |year|
        assert_equal Date.new(2020, 4, 15), LeadershipMember.find_by!(year:, person: @ranger, team: @mentor_cadre).join_date
        assert_equal Date.new(2023, 11, 1), LeadershipMember.find_by!(year:, person: @other_ranger, team: @mentor_cadre).join_date
      end

      assert_includes report, "Join dates: 1 seats from spreadsheet, 1 from team log, 0 rows left blank by guard"
    end
  end

  test "multiple person_team_log rows for the same person and team use the earliest joined_on" do
    PersonTeamLog.create!(person: @ranger, team: @mentor_cadre,
                          joined_on: Date.new(2019, 6, 1), left_on: Date.new(2021, 9, 1))
    PersonTeamLog.create!(person: @ranger, team: @mentor_cadre,
                          joined_on: Date.new(2023, 3, 1))

    with_workbook(
      "2025" => [
        ["Team", "Handle", "Start Date"],
        ["Mentor", @ranger.callsign, Date.new(2024, 11, 1)]
      ]
    ) do |path|
      LeadershipLedgerImport.new(path, commit: true).run

      row = LeadershipMember.find_by!(year: 2025, person: @ranger, team: @mentor_cadre)
      assert_equal Date.new(2019, 6, 1), row.join_date
    end
  end

  test "handle-only, typed-team-name, and other-team person_team_log rows do not leak" do
    PersonTeamLog.create!(person: @ranger, team: @hq_window, joined_on: Date.new(2018, 1, 1))

    with_workbook(
      "2025" => [
        ["Team", "Handle", "Start Date"],
        ["Mentor", @ranger.callsign, Date.new(2024, 11, 1)],
        ["Ops Team", @ranger.callsign, Date.new(2024, 11, 1)],
        ["HQ Window Cadre", "OutsideHandle", Date.new(2024, 11, 1)]
      ]
    ) do |path|
      report = LeadershipLedgerImport.new(path, commit: true).run

      assert_equal Date.new(2024, 11, 1),
                   LeadershipMember.find_by!(year: 2025, person: @ranger, team: @mentor_cadre).join_date
      assert_equal Date.new(2024, 11, 1),
                   LeadershipMember.find_by!(year: 2025, person: @ranger, team_name: "Ops Team").join_date
      assert_equal Date.new(2024, 11, 1),
                   LeadershipMember.find_by!(year: 2025, handle: "OutsideHandle", team: @hq_window).join_date
      assert_includes report, "Join dates: 3 seats from spreadsheet, 0 from team log, 0 rows left blank by guard"
    end
  end

  test "re-run fills blank join dates on existing rows with audit log, keeps existing join dates, and leaves dry run untouched" do
    PersonTeamLog.create!(person: @ranger, team: @mentor_cadre, joined_on: Date.new(2021, 5, 1))
    PersonTeamLog.create!(person: @other_ranger, team: @mentor_cadre, joined_on: Date.new(2019, 1, 1))

    blank_row = LeadershipMember.create!(
      year: 2025,
      person: @ranger,
      team: @mentor_cadre,
      role: LeadershipMember::ROLE_OPS_REP,
      join_date: nil,
      start_date: Date.new(2024, 11, 1),
      end_date: Date.new(2025, 6, 15),
      notes: "Keep me"
    )
    filled_row = LeadershipMember.create!(
      year: 2025,
      person: @other_ranger,
      team: @mentor_cadre,
      role: LeadershipMember::ROLE_MEMBER,
      join_date: Date.new(2022, 8, 1),
      start_date: Date.new(2024, 11, 1),
      end_date: nil,
      notes: "Already has join date"
    )
    earlier_open = LeadershipMember.create!(
      year: 2024,
      person: @ranger,
      team: @mentor_cadre,
      role: LeadershipMember::ROLE_MEMBER,
      join_date: Date.new(2021, 5, 1),
      start_date: Date.new(2023, 11, 1),
      end_date: nil
    )

    with_workbook(
      "2025" => [
        ["Team", "Handle", "Role", "Start Date", "Notes"],
        ["Mentor", @ranger.callsign, "Member", Date.new(2024, 11, 1), "Sheet note"],
        ["Mentor", @other_ranger.callsign, "Member", Date.new(2024, 11, 1), "Other note"]
      ]
    ) do |path|
      ActionLog.delete_all

      dry_report = LeadershipLedgerImport.new(path, commit: false).run
      assert_nil blank_row.reload.join_date
      assert_equal 0, ActionLog.count
      assert_includes dry_report,
                      "2025: 2 read, 0 would be imported, 2 already in the ledger, 0 skipped, 0 rows without a handle, " \
                      "1 join date would be filled on existing rows"

      commit_report = LeadershipLedgerImport.new(path, commit: true).run
      assert_includes commit_report,
                      "2025: 2 read, 0 imported, 2 already in the ledger, 0 skipped, 0 rows without a handle, " \
                      "1 join date filled on existing rows"

      blank_row.reload
      assert_equal Date.new(2021, 5, 1), blank_row.join_date
      assert_equal Date.new(2024, 11, 1), blank_row.start_date
      assert_equal Date.new(2025, 6, 15), blank_row.end_date
      assert_equal LeadershipMember::ROLE_OPS_REP, blank_row.role
      assert_equal "Keep me", blank_row.notes

      filled_row.reload
      assert_equal Date.new(2022, 8, 1), filled_row.join_date
      assert_equal "Already has join date", filled_row.notes

      # Updating join_date on blank_row must not cascade its end_date to earlier_open.
      assert_nil earlier_open.reload.end_date

      logs = ActionLog.where(event: "leadership-member-update").to_a
      assert_equal 1, logs.size
      assert_equal LeadershipLedgerImport::JOIN_DATE_AUDIT_REASON, logs.first.message
      assert_nil logs.first.person_id
    end
  end

  test "a not-confirmed row on an earlier tab does not set the join date" do
    with_workbook(
      "2023" => [
        ["Team", "Handle", "Confirmed 2023", "Start Date"],
        ["Mentor", @ranger.callsign, "no", Date.new(2022, 11, 1)]
      ],
      "2025" => [
        ["Team", "Handle", "Start Date"],
        ["Mentor", @ranger.callsign, Date.new(2024, 11, 1)]
      ]
    ) do |path|
      LeadershipLedgerImport.new(path, commit: true).run

      row = LeadershipMember.find_by!(year: 2025, person: @ranger, team: @mentor_cadre)
      assert_equal Date.new(2024, 11, 1), row.join_date
    end
  end

  test "guard leaves join date blank and reports when person_team_log joined_on is before FIRST_DATE" do
    PersonTeamLog.create!(person: @ranger, team: @mentor_cadre, joined_on: Date.new(1990, 6, 1))

    with_workbook(
      "2025" => [
        ["Team", "Handle", "Start Date"],
        ["Mentor", @ranger.callsign, Date.new(2024, 11, 1)]
      ]
    ) do |path|
      report = LeadershipLedgerImport.new(path, commit: true).run

      row = LeadershipMember.find_by!(year: 2025, person: @ranger, team: @mentor_cadre)
      assert_nil row.join_date
      assert_includes report, "Join dates: 0 seats from spreadsheet, 0 from team log, 1 rows left blank by guard"
      assert_includes report, "Join dates left blank:"
      assert_includes report, "2025: 1 row: join date is before 1992 (row 2)"
    end
  end

  test "loads person_team_log join dates in a single grouped query regardless of row count" do
    third_ranger = create_person("Canyon")
    PersonTeamLog.create!(person: @ranger, team: @mentor_cadre, joined_on: Date.new(2020, 1, 1))
    PersonTeamLog.create!(person: @other_ranger, team: @hq_window, joined_on: Date.new(2021, 1, 1))
    PersonTeamLog.create!(person: third_ranger, team: @ombuds, joined_on: Date.new(2022, 1, 1))

    with_workbook(
      "2024" => [
        ["Team", "Handle", "Start Date"],
        ["Mentor", @ranger.callsign, Date.new(2023, 11, 1)],
        ["HQ Window Cadre", @other_ranger.callsign, Date.new(2023, 11, 1)],
        ["Ombuds", third_ranger.callsign, Date.new(2023, 11, 1)]
      ],
      "2025" => [
        ["Team", "Handle", "Start Date"],
        ["Mentor", @ranger.callsign, Date.new(2024, 11, 1)],
        ["HQ Window Cadre", @other_ranger.callsign, Date.new(2024, 11, 1)],
        ["Ombuds", third_ranger.callsign, Date.new(2024, 11, 1)]
      ]
    ) do |path|
      assert_queries_match(/FROM `person_team_log`/i, count: 1) do
        LeadershipLedgerImport.new(path, commit: false).run
      end
    end
  end

  private

  def load_leadership_import_task
    unless Rake::Task.task_defined?("leadership:import")
      Rake::TaskManager.record_task_metadata = true
      Rails.application.load_tasks
    end
    Rake::Task["leadership:import"]
  end

  # Writes a minimal, valid .xlsx workbook using rubyzip with both STORED and
  # DEFLATED entries so the stdlib zip reader exercises both compression paths.
  def with_workbook(tabs)
    shared = []
    shared_index = {}
    intern = lambda do |text|
      shared_index[text] ||= begin
        shared << text
        shared.size - 1
      end
    end

    sheet_entries = tabs.each_with_index.map do |(name, rows), idx|
      sheet_num = idx + 1
      rel_id = "rId#{sheet_num}"
      target = "worksheets/sheet#{sheet_num}.xml"
      xml = build_sheet_xml(rows, intern)
      { name:, rel_id:, target:, xml: }
    end

    workbook_xml = <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"
                xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
        <sheets>
          #{sheet_entries.each_with_index.map { |s, i| %(<sheet name="#{xml_escape(s[:name])}" sheetId="#{i + 1}" r:id="#{s[:rel_id]}"/>) }.join("\n")}
        </sheets>
      </workbook>
    XML

    rels_xml = <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        #{sheet_entries.map { |s| %(<Relationship Id="#{s[:rel_id]}" Target="#{s[:target]}"/>) }.join("\n")}
      </Relationships>
    XML

    shared_xml = <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" count="#{shared.size}" uniqueCount="#{shared.size}">
        #{shared.map { |text| "<si><t>#{xml_escape(text)}</t></si>" }.join("\n")}
      </sst>
    XML

    Tempfile.create(["ledger-import-test", ".xlsx"]) do |file|
      Zip::OutputStream.open(file.path) do |zos|
        write_zip_entry(zos, "xl/workbook.xml", workbook_xml, Zip::Entry::STORED)
        write_zip_entry(zos, "xl/_rels/workbook.xml.rels", rels_xml, Zip::Entry::DEFLATED)
        write_zip_entry(zos, "xl/sharedStrings.xml", shared_xml, Zip::Entry::DEFLATED)
        sheet_entries.each do |entry|
          write_zip_entry(zos, "xl/#{entry[:target]}", entry[:xml], Zip::Entry::DEFLATED)
        end
      end
      yield file.path
    end
  end

  def write_zip_entry(zos, name, content, compression_method)
    entry = Zip::Entry.new(nil, name, compression_method:)
    zos.put_next_entry(entry)
    zos.write(content)
  end

  def build_sheet_xml(rows, intern)
    row_xml = rows.each_with_index.map do |cells, row_idx|
      row_num = row_idx + 1
      cells_xml = cells.each_with_index.filter_map do |value, col_idx|
        next if value.nil?

        ref = "#{col_letter(col_idx)}#{row_num}"
        case value
        when String
          idx = intern.call(value)
          %(<c r="#{ref}" t="s"><v>#{idx}</v></c>)
        when Date
          serial = (value - LeadershipLedgerImport::EXCEL_EPOCH).to_i
          %(<c r="#{ref}"><v>#{serial}</v></c>)
        when Integer
          %(<c r="#{ref}"><v>#{value}</v></c>)
        when Array
          if value[0] == :formula
            %(<c r="#{ref}"><f>#{xml_escape(value[1])}</f><v>#{xml_escape(value[2].to_s)}</v></c>)
          elsif value[0] == :shared_formula
            %(<c r="#{ref}"><f t="shared" si="0"/><v>#{xml_escape(value[1].to_s)}</v></c>)
          end
        end
      end.join
      %(<row r="#{row_num}">#{cells_xml}</row>)
    end.join("\n")

    <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
        <sheetData>
          #{row_xml}
        </sheetData>
      </worksheet>
    XML
  end

  def col_letter(index)
    result = +""
    n = index + 1
    while n.positive?
      n, rem = (n - 1).divmod(26)
      result.prepend((65 + rem).chr)
    end
    result
  end

  def xml_escape(text)
    text.to_s.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;").gsub('"', "&quot;")
  end
end
