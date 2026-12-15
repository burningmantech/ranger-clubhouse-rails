# frozen_string_literal: true

require "test_helper"

class People::LeadershipLedgerControllerTest < ActionDispatch::IntegrationTest
  include ActiveSupport::Testing::TimeHelpers
  include AuthenticationTestHelper
  include DomIdTestHelper
  include EscapedMarkupTestHelper
  include PersonTestFactory
  include ReportCardTestHelper # card_answer / assert_no_card_question
  include TimesheetAdminTestHelper # ensure_role / grant_role

  setup do
    travel_to Time.zone.local(2026, 8, 15, 12, 0, 0)
    Rails.cache.clear
    Current.reset
    Current.groundhog_day_time = nil

    @event_manager = create_person("EventLead")
    @admin = create_person("LedgerAdmin")
    @plain_ranger = create_person("PlainRanger")
    @cadre_editor = create_person("CadreEditor")

    ensure_role(Role::ADMIN, "Admin")
    ensure_role(Role::EVENT_MANAGEMENT, "Event Management")
    ensure_role(Role::EVENT_MANAGEMENT_ON_PLAYA, "Event Management On Playa")

    grant_role(@event_manager, Role::EVENT_MANAGEMENT)
    grant_role(@admin, Role::ADMIN)
    grant_role(@admin, Role::EVENT_MANAGEMENT)
    grant_role(@cadre_editor, Role::EVENT_MANAGEMENT)

    @cadre = teams(:mentor_cadre)
    @delegation = teams(:khaki_team)
    @inactive_cadre = teams(:inactive_cadre)
    PersonTeam.create!(person_id: @cadre_editor.id, team_id: @cadre.id)
  end

  teardown do
    Current.groundhog_day_time = nil
    Current.person = nil
    Current.reset
    Rails.cache.clear
    travel_back
  end

  # ==========================================================================
  # Authorization & year handling
  # ==========================================================================

  test "signed out visitors are sent to sign in" do
    get people_leadership_ledger_path
    assert_redirected_to root_path

    get people_leadership_ledger_roster_path
    assert_redirected_to root_path
  end

  test "a Ranger without Event Management is refused" do
    sign_in_as(@plain_ranger)

    get people_leadership_ledger_path
    assert_redirected_to me_root_path
    assert_equal "Event Management role required to access the Ranger Leadership Ledger.", flash[:error]

    get people_leadership_ledger_roster_path
    assert_redirected_to me_root_path
  end

  test "Event Management gets the page with its heading, description and one h1" do
    sign_in_as(@event_manager)

    get people_leadership_ledger_path

    assert_response :success
    assert_select "h1#leadership-ledger-header", count: 1, text: "2026 Ranger Leadership / Cadre and Ops Team Members"
    assert_select "[aria-labelledby=leadership-ledger-header]",
                  text: /Who serves on each cadre, delegation and the Ops Team in the 2026 event cycle, and when they joined or left\./
    assert_select "[aria-labelledby=leadership-ledger-header]", text: /Nov 1, 2025/, count: 0
    assert_select "p.text-lg", text: /2026 event cycle: Nov 1, 2025 to Oct 31, 2026/
    assert_select "p.text-lg .badge", text: "Current Event Cycle"
    assert_select "[role=alert]", text: /Prior event cycle\./, count: 0
    assert_no_escaped_markup
    assert_unique_dom_ids
  end

  test "year 1992 is honoured and year 1991 falls back to the current year" do
    sign_in_as(@event_manager)

    get people_leadership_ledger_path(year: 1992)
    assert_response :success
    assert_select "[aria-labelledby=leadership-ledger-header]", text: /in the 1992 event cycle, and when they joined or left\./
    assert_select "[aria-labelledby=leadership-ledger-header]", text: /Nov 1, 1991/, count: 0
    assert_select "p.text-lg", count: 0
    assert_select ".badge", text: "Current Event Cycle", count: 0
    assert_select ".empty-state", text: "No leadership members are recorded for 1992."
    assert_select "[role=alert]", text: /Prior event cycle\. 1992 event cycle: Nov 1, 1991 to Oct 31, 1992\./
    assert_select "[role=alert] a[href=?]", people_leadership_ledger_path(year: 2026), text: "View the 2026 event cycle"

    get people_leadership_ledger_path(year: 1991)
    assert_response :success
    assert_select "[aria-labelledby=leadership-ledger-header]", text: /in the 2026 event cycle, and when they joined or left\./
    assert_select "p.text-lg", text: /2026 event cycle: Nov 1, 2025 to Oct 31, 2026/
    assert_select "p.text-lg .badge", text: "Current Event Cycle"
    assert_select "[role=alert]", text: /Prior event cycle\./, count: 0
  end

  test "from November 1 the ledger accepts the next season as current year, copies into it, and clamps it on October 31" do
    tinsel = create_person("Tinsel")
    create_member!(year: 2026, team: @cadre, person: tinsel, start_date: Date.new(2025, 11, 1))
    sign_in_as(@admin)

    travel_to Time.zone.local(2026, 10, 31, 12, 0, 0) do
      get people_leadership_ledger_path(year: 2027)
      assert_response :success
      assert_select "[aria-labelledby=leadership-ledger-header]", text: /in the 2026 event cycle, and when they joined or left\./
      assert_select "p.text-lg", text: /2026 event cycle: Nov 1, 2025 to Oct 31, 2026/
      assert_select "p.text-lg .badge", text: "Current Event Cycle"
    end

    travel_to Time.zone.local(2026, 11, 15, 12, 0, 0) do
      get people_leadership_ledger_path(year: 2027)
      assert_response :success
      assert_select "[aria-labelledby=leadership-ledger-header]", text: /in the 2027 event cycle, and when they joined or left\./
      assert_select "[aria-labelledby=leadership-ledger-header]", text: /Nov 1, 2026/, count: 0
      assert_select "p.text-lg", text: /2027 event cycle: Nov 1, 2026 to Oct 31, 2027/
      assert_select "p.text-lg .badge", text: "Current Event Cycle"
      assert_select "[role=alert]", text: /Prior event cycle\./, count: 0
      assert_select "select[name=year] option[value='2027']"
      assert_select "a[href=?][data-turbo-method=post]", people_leadership_ledger_copy_path(year: 2027),
                    text: /Copy 2026 Members/
      assert_equal "An event cycle runs November 1 to October 31 and is named for the year it ends in.",
                   card_answer("What is an event cycle?")

      post people_leadership_ledger_copy_path(year: 2027)
      assert_redirected_to people_leadership_ledger_path(year: 2027)
      assert_equal "1 member copied from 2026.", flash[:success]
      assert LeadershipMember.exists?(year: 2027, team: @cadre, person: tinsel)
    end
  end

  test "index with no year opens on the newest year with rows and hides Copy when that is not the current season" do
    tinsel = create_person("Tinsel")
    create_member!(year: 2024, team: @cadre, person: tinsel, start_date: Date.new(2023, 11, 1))
    create_member!(year: 2025, team: @cadre, person: tinsel, start_date: Date.new(2024, 11, 1))
    sign_in_as(@admin)

    get people_leadership_ledger_path

    assert_response :success
    assert_select "[aria-labelledby=leadership-ledger-header]", text: /in the 2025 event cycle, and when they joined or left\./
    assert_select "p.text-lg", count: 0
    assert_select ".badge", text: "Current Event Cycle", count: 0
    assert_select "[role=alert]", text: /Prior event cycle\. 2025 event cycle: Nov 1, 2024 to Oct 31, 2025\./
    assert_select "[role=alert] a[href=?]", people_leadership_ledger_path(year: 2026), text: "View the 2026 event cycle"
    assert_select "select[name=year] option[value='2025'][selected]"
    assert_select "a[href^=?]", people_leadership_ledger_copy_path, count: 0

    cells = css_select("section#ledger-team-#{@cadre.id} tbody tr").first.css("td:not([data-label=Email])").map { |td| td.text.strip }
    assert_equal ["2024-11-01", "current member", "364"], cells[2..4]
  end

  test "index with no year falls back to the current season when the table is empty" do
    sign_in_as(@event_manager)

    travel_to Time.zone.local(2026, 11, 15, 12, 0, 0) do
      get people_leadership_ledger_path

      assert_response :success
      assert_select "[aria-labelledby=leadership-ledger-header]", text: /in the 2027 event cycle, and when they joined or left\./
      assert_select "p.text-lg", text: /2027 event cycle: Nov 1, 2026 to Oct 31, 2027/
      assert_select "p.text-lg .badge", text: "Current Event Cycle"
      assert_select "[role=alert]", text: /Prior event cycle\./, count: 0
      assert_select ".empty-state", text: "No leadership members are recorded for 2027."
    end
  end

  test "index with explicit current season shows its empty state even when earlier rows exist" do
    tinsel = create_person("Tinsel")
    create_member!(year: 2025, team: @cadre, person: tinsel, start_date: Date.new(2024, 11, 1))
    sign_in_as(@admin)

    get people_leadership_ledger_path(year: 2026)

    assert_response :success
    assert_select "[aria-labelledby=leadership-ledger-header]", text: /in the 2026 event cycle, and when they joined or left\./
    assert_select "p.text-lg", text: /2026 event cycle: Nov 1, 2025 to Oct 31, 2026/
    assert_select "p.text-lg .badge", text: "Current Event Cycle"
    assert_select "[role=alert]", text: /Prior event cycle\./, count: 0
    assert_select ".empty-state", text: "No leadership members are recorded for 2026."
    assert_select "a[href=?][data-turbo-method=post]", people_leadership_ledger_copy_path(year: 2026),
                  text: /Copy 2025 Members/
  end

  test "roster and CSV with no year open on the newest year with rows" do
    tinsel = create_person("Tinsel")
    create_member!(year: 2024, team: @cadre, person: tinsel, start_date: Date.new(2023, 11, 1))
    create_member!(year: 2025, team: @cadre, person: tinsel, start_date: Date.new(2024, 11, 1))
    sign_in_as(@event_manager)

    get people_leadership_ledger_roster_path
    assert_response :success
    assert_select "h1", text: "2025 Leadership Roster"

    get people_leadership_ledger_path(format: :csv)
    assert_response :success
    assert_includes response.headers["Content-Disposition"], "leadership-ledger-2025.csv"
  end

  # ==========================================================================
  # Onboarding form card and member form notice
  # ==========================================================================

  test "the onboarding card sits above How This Page Works and disappears when the setting is blank" do
    sign_in_as(@event_manager)
    default_url = Setting.get_value(Setting::CADRE_MEMBER_ON_OFF_BOARDING_FORM_URL)

    get people_leadership_ledger_path
    assert_response :success
    assert_select "#leadership-boarding-form h2", text: /Cadre Membership On and Off Boarding Form/
    assert_select "#leadership-boarding-form", text: /Someone joining or leaving a cadre\?/
    assert_select "#leadership-boarding-form",
                  text: /Fill in this form too\. Adding or ending a member on this ledger does not submit it\./
    assert_select "#leadership-boarding-form a[href=?][target=_blank]", default_url,
                  text: /#{People::LeadershipLedgerHelper::BOARDING_FORM_LABEL}/
    assert_select ".button-row a[href=?]", default_url, count: 0
    assert_no_card_question "Someone joining or leaving a cadre?"

    assert_select "details summary", text: /How This Page Works/
    card_pos = response.body.index('id="leadership-boarding-form"')
    how_pos = response.body.index("How This Page Works")
    details_pos = how_pos && response.body.rindex("<details", how_pos)
    assert card_pos && details_pos && card_pos < details_pos,
           "expected #leadership-boarding-form to appear before the How This Page Works disclosure"

    Setting.find!(Setting::CADRE_MEMBER_ON_OFF_BOARDING_FORM_URL).update!(value: "")
    get people_leadership_ledger_path
    assert_response :success
    assert_select "#leadership-boarding-form", count: 0
    assert_select "a[href=?]", default_url, count: 0
  end

  test "the member form shows the onboarding notice on new, edit and 422 re-renders and hides it when blank" do
    tinsel = create_person("Tinsel")
    member = create_member!(team: @cadre, person: tinsel, start_date: Date.new(2026, 1, 1))
    default_url = Setting.get_value(Setting::CADRE_MEMBER_ON_OFF_BOARDING_FORM_URL)
    sign_in_as(@admin)

    get people_new_leadership_ledger_member_path(year: 2026)
    assert_response :success
    assert_select "[role=alert]", text: /Saving here does not submit the/
    assert_select "[role=alert] a[href=?][target=_blank]", default_url,
                  text: /Cadre Membership On and Off Boarding Form/

    get people_edit_leadership_ledger_member_path(member)
    assert_response :success
    assert_select "[role=alert]", text: /Saving here does not submit the/
    assert_select "[role=alert] a[href=?][target=_blank]", default_url,
                  text: /Cadre Membership On and Off Boarding Form/

    post people_leadership_ledger_path, params: { leadership_member: { year: 2026, team_id: @cadre.id } }
    assert_response :unprocessable_entity
    assert_select "[role=alert]", text: /Saving here does not submit the/
    assert_select "[role=alert] a[href=?][target=_blank]", default_url

    patch people_leadership_ledger_member_path(member), params: { leadership_member: { start_date: "" } }
    assert_response :unprocessable_entity
    assert_select "[role=alert]", text: /Saving here does not submit the/
    assert_select "[role=alert] a[href=?][target=_blank]", default_url

    Setting.find!(Setting::CADRE_MEMBER_ON_OFF_BOARDING_FORM_URL).update!(value: "")

    get people_new_leadership_ledger_member_path(year: 2026)
    assert_response :success
    assert_select "[role=alert]", text: /Saving here does not submit the/, count: 0
    assert_select "a[href=?]", default_url, count: 0

    get people_edit_leadership_ledger_member_path(member)
    assert_response :success
    assert_select "[role=alert]", text: /Saving here does not submit the/, count: 0
    assert_select "a[href=?]", default_url, count: 0
  end

  # ==========================================================================
  # Sections, facts line, ops reps, table cells and escaping
  # ==========================================================================

  test "sections list Council first with facts line, Inactive badge, Ops Team rep callout and formatted table cells" do
    council = Team.create!(id: Team::COUNCIL_CADRE, title: "Zebra Council", type: Team::TYPE_CADRE,
                           branch: "Council", email: "council@rangers.example", active: true)
    @cadre.update!(branch: Team::BRANCH_NONE, email: nil)
    @inactive_cadre.update!(branch: "Operations", email: nil)

    tinsel = create_person("Tinsel")
    marmot = create_person("Marmot")
    ferrous = create_person("Ferrous")

    create_member!(team: council, person: tinsel, role: LeadershipMember::ROLE_OPS_REP,
                   join_date: Date.new(2021, 3, 15), start_date: Date.new(2026, 8, 1),
                   year_round_contributor: true, notes: "Leads calls")
    create_member!(team: council, person: marmot, role: LeadershipMember::ROLE_OPS_REP,
                   start_date: Date.new(2026, 1, 1), end_date: Date.new(2026, 6, 14),
                   year_round_contributor: false, notes: "Stepped down")
    create_member!(team: council, person: nil, handle: "Morgan Tate", role: LeadershipMember::ROLE_ADMIN,
                   start_date: Date.new(2026, 8, 5), year_round_contributor: false, notes: nil)
    create_member!(team: @cadre, person: ferrous, role: LeadershipMember::ROLE_EMERITUS,
                   start_date: Date.new(2026, 8, 10))
    create_member!(team: @inactive_cadre, person: tinsel, role: LeadershipMember::ROLE_MEMBER,
                   start_date: Date.new(2026, 8, 10))
    create_member!(team: nil, team_name: "Ops Team", person: tinsel, role: LeadershipMember::ROLE_MEMBER,
                   start_date: Date.new(2026, 8, 10))

    sign_in_as(@admin)
    get people_leadership_ledger_path

    assert_response :success
    assert_no_escaped_markup
    assert_unique_dom_ids

    # Council first, then remaining teams A to Z (Inactive Cadre, Mentor Cadre, Ops Team).
    ops_team_id = LeadershipLedger.section_id(nil, "Ops Team")
    section_ids = css_select("section[id^=ledger-]").map { |el| el["id"] }
    assert_equal [
      "ledger-team-#{Team::COUNCIL_CADRE}",
      "ledger-team-#{@inactive_cadre.id}",
      "ledger-team-#{@cadre.id}",
      ops_team_id
    ], section_ids

    # Facts line: Council shows branch, type, mailto, Cadre Directory: yes, and current/former counts.
    assert_select "section#ledger-team-#{Team::COUNCIL_CADRE} p.text-stone-muted" do |elements|
      text = elements.first.text.squish
      assert_includes text, "Council branch · Cadre · council@rangers.example · Cadre Directory: yes · 2 current members, 1 former"
    end
    assert_select "section#ledger-team-#{Team::COUNCIL_CADRE} a[href='mailto:council@rangers.example']"

    # Branch left out when "none"; email omitted when blank.
    assert_select "section#ledger-team-#{@cadre.id} p.text-stone-muted" do |elements|
      text = elements.first.text.squish
      assert_equal "Cadre · Cadre Directory: yes · 1 current member", text
    end

    # Inactive badge on inactive team.
    assert_select "section#ledger-team-#{@inactive_cadre.id} [role=heading] .badge", text: "Inactive"

    # Typed team name facts line.
    assert_select "section##{ops_team_id} p.text-stone-muted" do |elements|
      assert_equal "No Clubhouse team · Cadre Directory: no · 1 current member", elements.first.text.squish
    end

    # Ops Team Representative callout names only current ops reps (Tinsel, not former ops rep Marmot).
    assert_select "section#ledger-team-#{Team::COUNCIL_CADRE} [role=alert]", text: /Ops Team Representative:\s*Tinsel/
    assert_select "section#ledger-team-#{Team::COUNCIL_CADRE} [role=alert]", text: /Marmot/, count: 0

    # Table headings and formatted row cells inside Council section.
    council_headings = css_select("section#ledger-team-#{Team::COUNCIL_CADRE} thead th").map { |th| th.text.strip }
    assert_equal ["Callsign or Handle", "Email", "Role", "Join Date", "Event Cycle Start", "End Date", "Event Cycle Days", "Tenure", "40hrs Year-Round", "Notes", "Actions"],
                 council_headings

    # Rows sorted by name: Marmot, Morgan Tate, Tinsel.
    rows = css_select("section#ledger-team-#{Team::COUNCIL_CADRE} tbody tr")
    assert_equal 3, rows.size

    # Marmot (former ops rep -> Former Member, blank join date -> estimated tenure, mid-cycle end date, no "not ranger" badge).
    assert_equal "Marmot", rows[0].at_css("th > a").text.strip
    assert_nil rows[0].at_css("th .badge")
    marmot_cells = rows[0].css("td:not([data-label=Email])").map { |td| td.text.squish }
    assert_equal ["Former Member", "—", "2026-01-01", "2026-06-14 left mid-cycle", "164"], marmot_cells[0..4]
    assert_includes marmot_cells[5], "10y 7m 13d"
    assert_includes marmot_cells[5], "10 years, 7 months, 13 days"
    assert_includes marmot_cells[5], "Estimated: the Join Date is not recorded, so Tenure counts from Nov 1, 2015."
    assert_equal "10y 7m 13d", rows[0].css("td:not([data-label=Email])")[5].at_css("span[aria-hidden=true]").text.strip
    assert_equal "10 years, 7 months, 13 days", rows[0].css("td:not([data-label=Email])")[5].at_css("span.sr-only").text.strip
    assert_equal "Tenure", rows[0].css("td:not([data-label=Email])")[5]["data-label"]
    assert_equal ["no", "Stepped down"], marmot_cells[6..7]

    # Morgan Tate (handle -> "not ranger" badge, Administrative, current member muted, estimated tenure, dash for blank notes).
    assert_includes rows[1].at_css("th").text.squish, "Morgan Tate"
    assert_equal "not ranger", rows[1].at_css("th .badge").text.strip
    morgan_cells = rows[1].css("td:not([data-label=Email])").map { |td| td.text.strip }
    assert_equal ["Administrative", "—", "2026-08-05", "current member", "10"], morgan_cells[0..4]
    assert_includes morgan_cells[5], "10y 9m 14d"
    assert_equal ["no", "—"], morgan_cells[6..7]
    assert rows[1].at_css("td span.text-stone-muted")

    # Tinsel (current ops rep -> Ops Rep, join date shown, current member, plain tenure, yes, notes).
    assert_equal "Tinsel", rows[2].at_css("th > a").text.strip
    tinsel_cells = rows[2].css("td:not([data-label=Email])").map { |td| td.text.squish }
    assert_equal ["Ops Rep", "2021-03-15", "2026-08-01", "current member", "14"], tinsel_cells[0..4]
    assert_equal "5y 5m 0d", rows[2].css("td:not([data-label=Email])")[5].at_css("span[aria-hidden=true]").text.strip
    assert_equal "5 years, 5 months, 0 days", rows[2].css("td:not([data-label=Email])")[5].at_css("span.sr-only").text.strip
    assert_equal ["yes", "Leads calls"], tinsel_cells[6..7]

    # "How This Page Works" card explains End Date and Tenure.
    assert_match(/marked “left mid-cycle” when it is before the event cycle's last day/, card_answer("What does the End Date column show?"))
    assert_match(/including when a leaving date is in a later cycle/, card_answer("What does the End Date column show?"))
    assert_match(/shown as years, months and days \(for example “7y 6m 12d”\)/, card_answer("What is Tenure?"))
    assert_match(/When the Join Date is not recorded, Tenure counts from Nov 1, 2015, or from the Event Cycle Start when that is earlier/,
                 card_answer("What is Tenure?"))

    # Consulting / Emeritus label on Mentor Cadre.
    assert_select "section#ledger-team-#{@cadre.id} tbody td", text: "Consulting / Emeritus"

    # A full-season leaver (October 31) shows the date only, with no "left mid-season" note.
    create_member!(year: 2025, team: @cadre, person: tinsel, start_date: Date.new(2024, 11, 1), end_date: Date.new(2025, 10, 31))
    get people_leadership_ledger_path(year: 2025)
    assert_response :success
    oct_end_cell = css_select("section#ledger-team-#{@cadre.id} tbody tr").first.css("td:not([data-label=Email])")[3].text.squish
    assert_equal "2025-10-31", oct_end_cell
  end

  test "a callsign links to its person page, and only a reader who may see email gets the addresses" do
    create_member!
    create_member!(person: nil, handle: "Morgan Tate", email: "morgan@example.com")
    person_link = "tbody th a[href='#{person_path(@event_manager)}']"

    sign_in_as(@event_manager)
    get people_leadership_ledger_path
    assert_select person_link, text: "EventLead"
    assert_select "thead th", text: "Email", count: 0
    assert_select "tbody a[href^='mailto:']", count: 0

    sign_in_as(@admin)
    get people_leadership_ledger_path
    assert_select person_link, text: "EventLead"
    assert_select "thead th", text: "Email"
    assert_select "tbody td[data-label=Email] a[href='mailto:eventlead@example.com']"
    assert_select "tbody td[data-label=Email] a[href='mailto:morgan@example.com']"
    assert_select "tbody td[data-label=Email] button[data-copy-to-clipboard-content-value='morgan@example.com']" \
                  "[aria-label=\"Copy Morgan Tate's email address\"]"

    get people_leadership_ledger_roster_path
    assert_select "tbody td[data-label=Email] button[data-copy-to-clipboard-content-value='eventlead@example.com']"
  end

  test "markup inside handles, team names and notes is escaped" do
    create_member!(team: nil, team_name: "<b>Ops</b>", person: nil,
                   handle: "<script>alert(1)</script>", notes: "<img src=x onerror=alert(1)>")
    sign_in_as(@event_manager)

    get people_leadership_ledger_path

    assert_response :success
    assert_select "tbody script", count: 0
    assert_select "tbody img", count: 0
    assert_select "b", text: "Ops", count: 0
    assert_select "img[onerror]", count: 0
    assert css_select("script").none? { |el| el.text.include?("alert(1)") }
    assert_includes response.body, "&lt;script&gt;alert(1)&lt;/script&gt;"
    assert_includes response.body, "&lt;img src=x onerror=alert(1)&gt;"
    assert_includes response.body, "&lt;b&gt;Ops&lt;/b&gt;"
  end

  test "typed team names with colliding slugs render unique section ids and filter independently" do
    create_member!(team: nil, team_name: "Ops Team", person: nil, handle: "Morgan")
    create_member!(team: nil, team_name: "Ops-Team", person: nil, handle: "Quill")
    sign_in_as(@event_manager)

    get people_leadership_ledger_path(year: 2026)

    assert_response :success
    assert_unique_dom_ids
    space_id = LeadershipLedger.section_id(nil, "Ops Team")
    hyphen_id = LeadershipLedger.section_id(nil, "Ops-Team")
    assert_select "select[name='filter[team]'] option[value=?]", space_id, text: "Ops Team"
    assert_select "select[name='filter[team]'] option[value=?]", hyphen_id, text: "Ops-Team"

    get people_leadership_ledger_path(year: 2026, filter: { team: hyphen_id })
    assert_response :success
    assert_select "section##{hyphen_id}", count: 1
    assert_select "section##{space_id}", count: 0
  end

  # ==========================================================================
  # Filters, chips, empty states and CSV
  # ==========================================================================

  test "filters narrow rows alone and combined, show chips and counts, and ignore bad values" do
    tinsel = create_person("Tinsel")
    marmot = create_person("Marmot")
    create_member!(team: @cadre, person: tinsel, role: LeadershipMember::ROLE_OPS_REP)
    create_member!(team: @cadre, person: marmot, role: LeadershipMember::ROLE_OPS_REP,
                   end_date: Date.new(2026, 5, 1))
    create_member!(team: @delegation, person: nil, handle: "Dusty", role: LeadershipMember::ROLE_EMERITUS)
    sign_in_as(@event_manager)

    # Team filter
    cadre_id = LeadershipLedger.section_id(@cadre.id, nil)
    get people_leadership_ledger_path(year: 2026, filter: { team: cadre_id })
    assert_select "#ledger-filters", text: /Showing 2 of 3 members/
    assert_select "a[aria-label=?]", "Remove filter: Team: #{@cadre.title}"
    assert_select "section#ledger-team-#{@cadre.id}", count: 1
    assert_select "section#ledger-team-#{@delegation.id}", count: 0

    # Role filter ("former")
    get people_leadership_ledger_path(year: 2026, filter: { role: LeadershipLedger::FORMER })
    assert_select "#ledger-filters", text: /Showing 1 of 3 members/
    assert_select "a[aria-label=?]", "Remove filter: Role: Former Member"
    assert_select "tbody tr", count: 1

    # Name filter + combined
    get people_leadership_ledger_path(year: 2026, filter: { team: cadre_id, role: LeadershipMember::ROLE_OPS_REP, name: "Tinsel" })
    assert_select "#ledger-filters", text: /Showing 1 of 3 members/
    assert_select "a[aria-label=?]", "Remove filter: Team: #{@cadre.title}"
    assert_select "a[aria-label=?]", "Remove filter: Role: Ops Rep"
    assert_select "a[aria-label=?]", "Remove filter: Callsign or Handle: Tinsel"

    # Empty state when valid filters combine to match nothing (filter bar stays, export button hidden)
    get people_leadership_ledger_path(year: 2026, filter: { team: cadre_id, name: "Dusty" })
    assert_select ".empty-state", text: "No members match the current filters."
    assert_select "#ledger-filters", text: /Showing 0 of 3 members/
    assert_select "a", text: /Export CSV/, count: 0

    # "all", unknown team/role/name, array param, and bare ?filter=x narrow nothing and draw no chip
    get people_leadership_ledger_path(year: 2026, filter: { team: "all", role: "all", name: "all" })
    assert_response :success
    assert_select "#ledger-filters", text: /Showing 3 of 3 members/
    assert_select "a[aria-label^='Remove filter:']", count: 0

    get people_leadership_ledger_path(year: 2026, filter: { team: "ledger-team-999999", role: "bogus", name: "NoSuchPerson" })
    assert_response :success
    assert_select "#ledger-filters", text: /Showing 3 of 3 members/
    assert_select "a[aria-label^='Remove filter:']", count: 0

    get people_leadership_ledger_path(year: 2026, filter: { name: ["Tinsel"] })
    assert_response :success
    assert_select "#ledger-filters", text: /Showing 3 of 3 members/
    assert_select "a[aria-label^='Remove filter:']", count: 0

    get people_leadership_ledger_path(year: 2026, filter: "x")
    assert_response :success
    assert_select "#ledger-filters", text: /Showing 3 of 3 members/
  end

  test "Callsign or Handle filter is a select of the year's distinct names with exact case-insensitive matching" do
    fox = create_person("Fox")
    create_member!(year: 2026, team: @cadre, person: fox, start_date: Date.new(2026, 1, 1))
    create_member!(year: 2026, team: @delegation, person: fox, start_date: Date.new(2026, 1, 1))
    create_member!(year: 2026, team: @cadre, person: nil, handle: "Foxtrot", start_date: Date.new(2026, 1, 1))
    create_member!(year: 2025, team: @cadre, person: nil, handle: "OnlyLastYear", start_date: Date.new(2025, 1, 1))
    sign_in_as(@event_manager)

    get people_leadership_ledger_path(year: 2026)
    assert_response :success
    assert_select "input[name='filter[name]']", count: 0
    options = css_select("select[name='filter[name]'] option").map { |opt| [opt.text.strip, opt["value"]] }
    assert_equal [["All", "all"], ["Fox", "Fox"], ["Foxtrot", "Foxtrot"]], options

    # Exact match across multiple sections, case-insensitive param selects listed spelling.
    get people_leadership_ledger_path(year: 2026, filter: { name: "FOX" })
    assert_response :success
    assert_select "#ledger-filters", text: /Showing 2 of 3 members/
    assert_select "a[aria-label=?]", "Remove filter: Callsign or Handle: Fox"
    assert_select "select[name='filter[name]'] option[value='Fox'][selected]"
    assert_select "section#ledger-team-#{@cadre.id} tbody tr", count: 1
    assert_select "section#ledger-team-#{@delegation.id} tbody tr", count: 1
    assert_select "tbody th", text: /Foxtrot/, count: 0

    # CSV follows the name filter.
    get people_leadership_ledger_path(year: 2026, filter: { name: "FOX" }, format: :csv)
    assert_response :success
    assert_equal 3, response.body.lines.size

    # Changing year with a name not on that year drops the filter cleanly.
    get people_leadership_ledger_path(year: 2025, filter: { name: "Fox" })
    assert_response :success
    assert_select "#ledger-filters", text: /Showing 1 of 1 member/
    assert_select "a[aria-label^='Remove filter:']", count: 0
  end

  test "empty year shows the empty state without filter bar or team jump list" do
    sign_in_as(@event_manager)

    get people_leadership_ledger_path(year: 2026)

    assert_response :success
    assert_select ".empty-state", text: "No leadership members are recorded for 2026."
    assert_select "#ledger-filters", count: 0
    assert_select "[data-controller=dropdown-fit]", count: 0
  end

  test "CSV exports the filtered view of the year with expected filename and rows" do
    @cadre.update!(branch: "Intake")
    tinsel = create_person("Tinsel")
    create_member!(team: @cadre, person: tinsel, role: LeadershipMember::ROLE_OPS_REP,
                   join_date: Date.new(2020, 4, 1), start_date: Date.new(2026, 8, 1),
                   year_round_contributor: true, notes: "Note 1")
    create_member!(team: @delegation, person: nil, handle: "Dusty", role: LeadershipMember::ROLE_MEMBER,
                   start_date: Date.new(2026, 8, 1))
    sign_in_as(@event_manager)

    get people_leadership_ledger_path(year: 2026, filter: { role: LeadershipMember::ROLE_OPS_REP }, format: :csv)

    assert_response :success
    assert_equal "text/csv; charset=utf-8", response.content_type
    assert_includes response.headers["Content-Disposition"], "leadership-ledger-2026.csv"

    lines = response.body.lines.map(&:chomp)
    assert_equal 2, lines.size
    assert_equal LeadershipLedger::CSV_HEADINGS.join(","), lines[0]
    assert_equal "Intake,#{@cadre.title},Tinsel,yes,Ops Rep,2020-04-01,2026-08-01,,no,14,6y 4m 14d,2327,no,yes,yes,Note 1", lines[1]
  end

  # ==========================================================================
  # Write-action visibility (Add Member, Copy, Edit, Actions column)
  # ==========================================================================

  test "a reader with no writable team sees no Add Member, Copy, Edit or Actions column" do
    tinsel = create_person("Tinsel")
    create_member!(team: @cadre, person: tinsel)
    sign_in_as(@event_manager)

    get people_leadership_ledger_path(year: 2026)

    assert_response :success
    assert_select "a", text: /Add Member/, count: 0
    assert_select "a", text: /Copy 2025 Members/, count: 0
    assert_no_card_question "What does Copy 2025 Members do?"
    assert_select "a", text: /Edit/, count: 0
    assert_select "th", text: "Actions", count: 0
    assert_select "a[href=?]", people_leadership_ledger_roster_path(year: 2026), text: /Leadership Roster/
  end

  test "a cadre member sees Add Member and Edit only on their own team, and never sees Copy" do
    tinsel = create_person("Tinsel")
    own_row = create_member!(team: @cadre, person: tinsel)
    other_row = create_member!(team: @delegation, person: tinsel)
    sign_in_as(@cadre_editor)

    get people_leadership_ledger_path(year: 2026)

    assert_response :success
    assert_select "a[href=?]", people_new_leadership_ledger_member_path(year: 2026), text: /Add Member/, count: 1
    assert_select "a[href^=?]", people_leadership_ledger_copy_path, count: 0
    assert_no_card_question(/What does Copy/)

    # Own section: Add Member in header + Actions column + Edit link.
    assert_select "section#ledger-team-#{@cadre.id} a[href=?]",
                  people_new_leadership_ledger_member_path(year: 2026, team_id: @cadre.id), count: 1
    assert_select "section#ledger-team-#{@cadre.id} th", text: "Actions", count: 1
    assert_select "section#ledger-team-#{@cadre.id} a[href=?]", people_edit_leadership_ledger_member_path(own_row), count: 1

    # Other section: no Add Member, no Actions column, no Edit link.
    assert_select "section#ledger-team-#{@delegation.id} a[href=?]",
                  people_new_leadership_ledger_member_path(year: 2026, team_id: @delegation.id), count: 0
    assert_select "section#ledger-team-#{@delegation.id} th", text: "Actions", count: 0
    assert_select "section#ledger-team-#{@delegation.id} a[href=?]", people_edit_leadership_ledger_member_path(other_row), count: 0
  end

  test "an Admin sees Add Member and Edit on every section including a typed-name section, and Copy only on the current year" do
    tinsel = create_person("Tinsel")
    team_row = create_member!(team: @delegation, person: tinsel)
    typed_row = create_member!(team: nil, team_name: "Ops Team", person: nil, handle: "Morgan")
    create_member!(year: 2025, team: @cadre, person: tinsel, start_date: Date.new(2025, 1, 1))
    sign_in_as(@admin)

    get people_leadership_ledger_path(year: 2026)

    assert_response :success
    assert_select "a[href=?][data-turbo-method=post][data-turbo-confirm]", people_leadership_ledger_copy_path(year: 2026),
                  text: /Copy 2025 Members/, count: 1
    assert_equal "It adds every current member of 2025 to 2026. Anyone already on the 2026 ledger is skipped.",
                 card_answer("What does Copy 2025 Members do?")
    assert_select "section#ledger-team-#{@delegation.id} a[href=?]",
                  people_new_leadership_ledger_member_path(year: 2026, team_id: @delegation.id), count: 1
    assert_select "section#ledger-team-#{@delegation.id} a[href=?]", people_edit_leadership_ledger_member_path(team_row), count: 1
    ops_team_id = LeadershipLedger.section_id(nil, "Ops Team")
    assert_select "section##{ops_team_id} a[href=?]",
                  people_new_leadership_ledger_member_path(year: 2026, team_name: "Ops Team"), count: 1
    assert_select "section##{ops_team_id} a[href=?]", people_edit_leadership_ledger_member_path(typed_row), count: 1

    # Prior year hides Copy button and its Q&A pair.
    get people_leadership_ledger_path(year: 2025)
    assert_select "a[href^=?]", people_leadership_ledger_copy_path, count: 0
    assert_no_card_question(/What does Copy/)
  end

  # ==========================================================================
  # Roster page
  # ==========================================================================

  test "roster lists each current member once with their teams and badge, excluding former members" do
    tinsel = create_person("Tinsel")
    marmot = create_person("Marmot")
    create_member!(year: 2025, team: @cadre, person: tinsel, start_date: Date.new(2025, 1, 1))
    create_member!(year: 2025, team: @delegation, person: tinsel, start_date: Date.new(2025, 1, 1))
    create_member!(year: 2025, team: @cadre, person: marmot, start_date: Date.new(2025, 1, 1),
                   end_date: Date.new(2025, 6, 1))
    create_member!(year: 2025, team: nil, team_name: "Ops Team", person: nil, handle: "Morgan",
                   start_date: Date.new(2025, 1, 1))
    sign_in_as(@event_manager)

    get people_leadership_ledger_roster_path(year: 2025)

    assert_response :success
    assert_select "h1", count: 1, text: "2025 Leadership Roster"
    assert_select "[aria-labelledby=leadership-roster-header]",
                  text: /Everyone who is a current member of Ranger leadership in the 2025 event cycle, listed once\./
    assert_select "[aria-labelledby=leadership-roster-header]", text: /Nov 1, 2024/, count: 0
    assert_select "p.text-lg", count: 0
    assert_select ".badge", text: "Current Event Cycle", count: 0
    assert_select "[role=alert]", text: /Prior event cycle\. 2025 event cycle: Nov 1, 2024 to Oct 31, 2025\./
    assert_select "[role=alert] a[href=?]", people_leadership_ledger_roster_path(year: 2026), text: "View the 2026 event cycle"
    assert_select "a[href=?]", people_leadership_ledger_path(year: 2025), text: /Leadership Ledger/
    assert_select "div.text-lg", text: "2 current members"

    rows = css_select("tbody tr")
    assert_equal 2, rows.size

    assert_includes rows[0].at_css("th").text.squish, "Morgan"
    assert_equal "not ranger", rows[0].at_css("th .badge").text.strip
    assert_equal "Ops Team", rows[0].at_css("td:not([data-label=Email])").text.strip

    assert_equal "Tinsel", rows[1].at_css("th").text.strip
    assert_nil rows[1].at_css("th .badge")
    assert_equal "#{@delegation.title}, #{@cadre.title}", rows[1].at_css("td:not([data-label=Email])").text.strip

    assert_no_escaped_markup
    assert_unique_dom_ids
  end

  test "roster shows an empty state when nobody is a current member for the year" do
    tinsel = create_person("Tinsel")
    create_member!(year: 2026, team: @cadre, person: tinsel, end_date: Date.new(2026, 4, 1))
    sign_in_as(@event_manager)

    get people_leadership_ledger_roster_path(year: 2026)

    assert_response :success
    assert_select "[aria-labelledby=leadership-roster-header]",
                  text: /Everyone who is a current member of Ranger leadership in the 2026 event cycle, listed once\./
    assert_select "[aria-labelledby=leadership-roster-header]", text: /Nov 1, 2025/, count: 0
    assert_select "p.text-lg", text: /2026 event cycle: Nov 1, 2025 to Oct 31, 2026/
    assert_select "p.text-lg .badge", text: "Current Event Cycle"
    assert_select "[role=alert]", text: /Prior event cycle\./, count: 0
    assert_select ".empty-state", text: "No one is a current member of Ranger leadership in 2026."
    assert_select "table", count: 0
  end

  # ==========================================================================
  # New form
  # ==========================================================================

  test "new is refused without a writable team" do
    sign_in_as(@event_manager)

    get people_new_leadership_ledger_member_path(year: 2026)

    assert_redirected_to people_leadership_ledger_path(year: 2026)
    assert_predicate flash[:error], :present?
  end

  test "new for a cadre member lists only their writable teams, required, with no Team Name field" do
    PersonTeam.create!(person_id: @cadre_editor.id, team_id: @inactive_cadre.id)
    sign_in_as(@cadre_editor)

    get people_new_leadership_ledger_member_path(year: 2025, team_id: @delegation.id, team_name: "Ops Team")

    assert_response :success
    assert_select "h1#leadership-member-header", text: "Add Leadership Member"
    assert_select "form[action=?][data-controller~=frame-refresh][data-frame-refresh-url-value=?]",
                  people_leadership_ledger_path, people_leadership_ledger_form_parts_path
    assert_select "form[novalidate]", count: 0
    assert_select "select[name='leadership_member[team_id]'][required]"
    assert_select "select[name='leadership_member[team_id]'] option[value='']", text: "Choose a team"
    assert_select "select[name='leadership_member[team_id]'] optgroup[label=Cadre] option", text: @cadre.title
    assert_select "select[name='leadership_member[team_id]'] optgroup[label=Cadre] option",
                  text: "#{@inactive_cadre.title} (inactive)"
    assert_select "select[name='leadership_member[team_id]'] option", text: @delegation.title, count: 0
    assert_select "select[name='leadership_member[team_id]'] option[selected]", count: 0
    assert_select "input[name='leadership_member[team_name]']", count: 0
    assert_select "input[name='leadership_member[year]'][value='2025']"
    assert_select "a", text: /Delete Member/, count: 0
    assert_no_escaped_markup
    assert_unique_dom_ids
  end

  test "new for an Admin offers every team, Team Name, preselected team_name, verbatim explanations and wired controls" do
    sign_in_as(@admin)

    get people_new_leadership_ledger_member_path(year: 2026, team_name: "Ops Team")

    assert_response :success
    assert_select "select[name='leadership_member[team_id]'] option[value='']", text: "No Clubhouse team"
    assert_select "select[name='leadership_member[team_id]'] optgroup[label=Delegation] option", text: @delegation.title
    assert_select "input[name='leadership_member[team_name]'][value='Ops Team']"
    assert_select "select[name='leadership_member[team_id]'][data-action='change->frame-refresh#refresh']" \
                  "[data-frame-refresh-frame-param='leadership-member-ranger']"
    assert_select "input[name='leadership_member[year]'][data-action='change->frame-refresh#refresh']" \
                  "[data-frame-refresh-frame-param='leadership-member-cycle']"
    assert_select "turbo-frame#leadership-member-ranger select[name='leadership_member[person_id]']" \
                  "[data-callsign-lookup-target=select]"
    assert_select "div[data-controller=callsign-lookup][data-callsign-lookup-group-value=?]",
                  People::LeadershipLedgerHelper::OTHER_RANGERS_GROUP
    assert_select "div[data-callsign-lookup-target=panel][hidden] div[data-autocomplete-url-value=?]",
                  people_leadership_ledger_suggest_path
    assert_select "turbo-frame#leadership-member-cycle",
                  text: /Did this person work a minimum of 40 hours, outside of any work on-playa, during the year cycle\? \(November 1, 2025 to August 30, 2026\)/
    assert_select "[role=alert]",
                  text: /These columns are used to track cadre membership over an event cycle from November 1st til October 31st\. Leave the "End Date" blank unless the person has left\. This date is updated to the last date of membership, only when the member leaves the cadre\./
  end

  test "new preselects a writable team_id" do
    sign_in_as(@cadre_editor)

    get people_new_leadership_ledger_member_path(year: 2026, team_id: @cadre.id)

    assert_response :success
    assert_select "select[name='leadership_member[team_id]'] option[value='#{@cadre.id}'][selected]"
  end

  test "new lists a writable team of an unexpected type in its own group after the known types" do
    extra_team = Team.create!(title: "Radio Workgroup", type: Team::TYPE_TEAM, active: true)
    extra_team.update_columns(type: "workgroup")
    sign_in_as(@admin)

    get people_new_leadership_ledger_member_path(year: 2026)

    assert_response :success
    assert_select "select[name='leadership_member[team_id]'] optgroup[label=workgroup] option", text: "Radio Workgroup"
    labels = css_select("select[name='leadership_member[team_id]'] optgroup").map { |el| el["label"] }
    assert_equal %w[Cadre Delegation Team workgroup], labels
  end

  # ==========================================================================
  # Create
  # ==========================================================================

  test "an Admin creates a Ranger row and a handle row, audits them, and lands on the section" do
    tinsel = create_person("Tinsel")
    sign_in_as(@admin)
    ActionLog.delete_all

    assert_difference "LeadershipMember.count", 1 do
      post people_leadership_ledger_path, params: {
        leadership_member: {
          team_id: @cadre.id, person_id: tinsel.id, year: 2025,
          role: LeadershipMember::ROLE_OPS_REP, join_date: "2020-06-15", start_date: "2025-01-01",
          year_round_contributor: "true", notes: "Chairs calls"
        }
      }
    end
    assert_equal Date.new(2020, 6, 15), LeadershipMember.find_by!(year: 2025, person: tinsel).join_date

    section_id = LeadershipLedger.section_id(@cadre.id, nil)
    assert_redirected_to people_leadership_ledger_path(year: 2025, section: section_id)
    assert_equal "Member added.", flash[:success]
    assert ActionLog.exists?(event: "leadership-member-create", person_id: @admin.id, target_person_id: tinsel.id)

    follow_redirect!
    assert_select "div[data-controller=scroll-to-element][data-scroll-to-element-id-value=?][hidden]", section_id

    # A made-up section parameter renders no scroll marker.
    get people_leadership_ledger_path(year: 2025, section: "ledger-team-999999")
    assert_select "div[data-controller=scroll-to-element]", count: 0

    assert_difference "LeadershipMember.count", 1 do
      post people_leadership_ledger_path, params: {
        leadership_member: {
          team_name: "Ops Team", handle: "Morgan Tate", email: "morgan@example.com",
          year: 2026, role: LeadershipMember::ROLE_ADMIN, start_date: "2026-01-01",
          year_round_contributor: "false"
        }
      }
    end
    assert_redirected_to people_leadership_ledger_path(year: 2026, section: LeadershipLedger.section_id(nil, "Ops Team"))
  end

  test "create and update return 422 when year_round_contributor is blank" do
    tinsel = create_person("Tinsel")
    sign_in_as(@admin)

    assert_no_difference "LeadershipMember.count" do
      post people_leadership_ledger_path, params: {
        leadership_member: {
          team_id: @cadre.id, person_id: tinsel.id, year: 2026,
          role: LeadershipMember::ROLE_MEMBER, start_date: "2026-01-01",
          year_round_contributor: ""
        }
      }
    end
    assert_response :unprocessable_entity

    member = create_member!(team: @cadre, person: tinsel, year_round_contributor: true)
    patch people_leadership_ledger_member_path(member), params: { leadership_member: { year_round_contributor: "" } }
    assert_response :unprocessable_entity
    assert_equal true, member.reload.year_round_contributor
  end

  test "a cadre member creates on their own team, is refused on another team or typed name, and gets 422 on blank team" do
    tinsel = create_person("Tinsel")
    sign_in_as(@cadre_editor)

    assert_difference "LeadershipMember.count", 1 do
      post people_leadership_ledger_path, params: {
        leadership_member: {
          team_id: @cadre.id, person_id: tinsel.id, year: 2026,
          role: LeadershipMember::ROLE_MEMBER, start_date: "2026-01-01"
        }
      }
    end
    assert_redirected_to people_leadership_ledger_path(year: 2026, section: LeadershipLedger.section_id(@cadre.id, nil))

    # Another team is refused.
    assert_no_difference "LeadershipMember.count" do
      post people_leadership_ledger_path, params: {
        leadership_member: {
          team_id: @delegation.id, person_id: tinsel.id, year: 2026,
          role: LeadershipMember::ROLE_MEMBER, start_date: "2026-01-01"
        }
      }
    end
    assert_redirected_to people_leadership_ledger_path(year: 2026)
    assert_predicate flash[:error], :present?

    # A typed team name is refused for a non-Admin.
    assert_no_difference "LeadershipMember.count" do
      post people_leadership_ledger_path, params: {
        leadership_member: {
          team_name: "Ops Team", person_id: tinsel.id, year: 2026,
          role: LeadershipMember::ROLE_MEMBER, start_date: "2026-01-01"
        }
      }
    end
    assert_redirected_to people_leadership_ledger_path(year: 2026)
    assert_predicate flash[:error], :present?

    # Neither team nor team name falls through to model validation at 422.
    assert_no_difference "LeadershipMember.count" do
      post people_leadership_ledger_path, params: {
        leadership_member: {
          team_id: "", team_name: "", person_id: tinsel.id, year: 2026,
          role: LeadershipMember::ROLE_MEMBER, start_date: "2026-01-01"
        }
      }
    end
    assert_response :unprocessable_entity
    assert_select "[role=alert]", text: /Choose a team or enter a team name\./
  end

  test "a refused save at 422 keeps what was typed including a Ranger picked outside the team under Other Rangers" do
    outsider = create_person("Outsider")
    sign_in_as(@admin)

    assert_no_difference "LeadershipMember.count" do
      post people_leadership_ledger_path, params: {
        leadership_member: {
          team_id: @cadre.id, person_id: outsider.id, year: 2026,
          role: LeadershipMember::ROLE_OPS_REP, start_date: "", notes: "Keep this note"
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select "select[name='leadership_member[person_id]'] optgroup[label=?] option[value='#{outsider.id}'][selected]",
                  People::LeadershipLedgerHelper::OTHER_RANGERS_GROUP, text: "Outsider"
    assert_select "textarea[name='leadership_member[notes]']", text: "Keep this note"
  end

  # ==========================================================================
  # Edit, Update and Destroy
  # ==========================================================================

  test "edit shows the stored values and Delete Member with the exact confirmation text" do
    tinsel = create_person("Tinsel")
    member = create_member!(team: @cadre, person: tinsel, notes: "Existing note")
    sign_in_as(@cadre_editor)

    get people_edit_leadership_ledger_member_path(member)

    assert_response :success
    assert_select "h1#leadership-member-header", text: "Edit Leadership Member"
    assert_select "textarea[name='leadership_member[notes]']", text: "Existing note"
    assert_select "a[href=?][data-turbo-method=delete]", people_leadership_ledger_member_path(member), text: /Delete Member/
    confirm_html = css_select("a[href='#{people_leadership_ledger_member_path(member)}'][data-turbo-method=delete]").first["data-turbo-confirm"]
    assert_includes Nokogiri::HTML5.fragment(confirm_html).at_css(".modal-body-content").text,
                    People::LeadershipLedgerHelper::DELETE_CONFIRM_MESSAGE
    assert_no_escaped_markup
    assert_unique_dom_ids
  end

  test "edit, update and destroy refuse rows on teams the reader may not write" do
    tinsel = create_person("Tinsel")
    other_row = create_member!(team: @delegation, person: tinsel)
    typed_row = create_member!(team: nil, team_name: "Ops Team", person: nil, handle: "Morgan")
    sign_in_as(@cadre_editor)

    [other_row, typed_row].each do |row|
      get people_edit_leadership_ledger_member_path(row)
      assert_redirected_to people_leadership_ledger_path(year: row.year)

      patch people_leadership_ledger_member_path(row), params: { leadership_member: { notes: "Nope" } }
      assert_redirected_to people_leadership_ledger_path(year: row.year)
      assert_nil row.reload.notes

      assert_no_difference "LeadershipMember.count" do
        delete people_leadership_ledger_member_path(row)
      end
      assert_redirected_to people_leadership_ledger_path(year: row.year)
    end
  end

  test "update saves, cascades end date with flash, refuses moving to an unwritable team, and returns 422 on errors" do
    tinsel = create_person("Tinsel")
    y2024 = create_member!(year: 2024, team: @cadre, person: tinsel, start_date: Date.new(2024, 1, 1))
    y2025 = create_member!(year: 2025, team: @cadre, person: tinsel, start_date: Date.new(2024, 1, 1))
    y2026 = create_member!(year: 2026, team: @cadre, person: tinsel, start_date: Date.new(2024, 1, 1))
    sign_in_as(@cadre_editor)

    # Moving to another team is refused and leaves the row unchanged.
    patch people_leadership_ledger_member_path(y2026), params: { leadership_member: { team_id: @delegation.id } }
    assert_redirected_to people_leadership_ledger_path(year: 2026)
    assert_equal @cadre.id, y2026.reload.team_id

    # Invalid update renders 422.
    patch people_leadership_ledger_member_path(y2026), params: { leadership_member: { start_date: "" } }
    assert_response :unprocessable_entity

    # Setting an end date closes earlier years and names them in the flash; join_date also updates.
    patch people_leadership_ledger_member_path(y2026), params: { leadership_member: { join_date: "2019-11-01", end_date: "2026-07-01" } }
    assert_redirected_to people_leadership_ledger_path(year: 2026, section: LeadershipLedger.section_id(@cadre.id, nil))
    assert_equal "Member saved. The end date was also set on their 2024 and 2025 records.", flash[:success]
    assert_equal Date.new(2019, 11, 1), y2026.reload.join_date
    assert_equal Date.new(2026, 7, 1), y2024.reload.end_date
    assert_equal Date.new(2026, 7, 1), y2025.reload.end_date
  end

  test "update flash reports earlier records left open when they start after the end date" do
    tinsel = create_person("Tinsel")
    marmot = create_person("Marmot")
    sign_in_as(@cadre_editor)

    # One row left open, none closed.
    y2025_only = create_member!(year: 2025, team: @cadre, person: tinsel, start_date: Date.new(2025, 6, 1))
    y2026_only = create_member!(year: 2026, team: @cadre, person: tinsel, start_date: Date.new(2025, 1, 1))
    patch people_leadership_ledger_member_path(y2026_only), params: { leadership_member: { end_date: "2025-04-01" } }
    assert_redirected_to people_leadership_ledger_path(year: 2026, section: LeadershipLedger.section_id(@cadre.id, nil))
    assert_equal "Member saved. Their 2025 record starts after that date, so it was left open.", flash[:success]
    assert_nil y2025_only.reload.end_date

    # One row closed plus one left open.
    y2024_closed = create_member!(year: 2024, team: @cadre, person: marmot, start_date: Date.new(2024, 1, 1))
    y2025_open = create_member!(year: 2025, team: @cadre, person: marmot, start_date: Date.new(2025, 6, 1))
    y2026_both = create_member!(year: 2026, team: @cadre, person: marmot, start_date: Date.new(2025, 1, 1))
    patch people_leadership_ledger_member_path(y2026_both), params: { leadership_member: { end_date: "2025-04-01" } }
    assert_equal "Member saved. The end date was also set on their 2024 record. " \
                 "Their 2025 record starts after that date, so it was left open.",
                 flash[:success]
    assert_equal Date.new(2025, 4, 1), y2024_closed.reload.end_date
    assert_nil y2025_open.reload.end_date
  end

  test "update that renames a handle and enters an end date closes rows under both names and names a shared year once" do
    dusty_2025 = create_member!(year: 2025, team: @cadre, person: nil, handle: "Dusty", start_date: Date.new(2025, 1, 1))
    sandy_2025 = create_member!(year: 2025, team: @cadre, person: nil, handle: "Sandy", start_date: Date.new(2025, 1, 1))
    dusty_2026 = create_member!(year: 2026, team: @cadre, person: nil, handle: "Dusty", start_date: Date.new(2025, 1, 1))
    sign_in_as(@cadre_editor)

    patch people_leadership_ledger_member_path(dusty_2026),
          params: { leadership_member: { handle: "Sandy", end_date: "2026-07-01" } }

    assert_redirected_to people_leadership_ledger_path(year: 2026, section: LeadershipLedger.section_id(@cadre.id, nil))
    assert_equal Date.new(2026, 7, 1), dusty_2025.reload.end_date
    assert_equal Date.new(2026, 7, 1), sandy_2025.reload.end_date
    assert_equal "Member saved. The end date was also set on their 2025 records.", flash[:success]
  end

  test "destroy removes the row, writes an audit entry and redirects to the section" do
    tinsel = create_person("Tinsel")
    member = create_member!(team: @cadre, person: tinsel)
    sign_in_as(@cadre_editor)
    ActionLog.delete_all

    assert_difference "LeadershipMember.count", -1 do
      delete people_leadership_ledger_member_path(member)
    end

    assert_redirected_to people_leadership_ledger_path(year: 2026, section: LeadershipLedger.section_id(@cadre.id, nil))
    assert_equal "Member deleted.", flash[:success]
    assert ActionLog.exists?(event: "leadership-member-delete", person_id: @cadre_editor.id, target_person_id: tinsel.id)
  end

  # ==========================================================================
  # Copy
  # ==========================================================================

  test "copy copies open rows into the current year and handles plural, singular and zero" do
    tinsel = create_person("Tinsel")
    marmot = create_person("Marmot")
    create_member!(year: 2025, team: @cadre, person: tinsel, start_date: Date.new(2025, 1, 1))
    create_member!(year: 2025, team: @delegation, person: marmot, start_date: Date.new(2025, 1, 1))
    sign_in_as(@admin)

    post people_leadership_ledger_copy_path(year: 2026)
    assert_redirected_to people_leadership_ledger_path(year: 2026)
    assert_equal "2 members copied from 2025.", flash[:success]

    # Pressing again with nothing left to copy gives the notice.
    post people_leadership_ledger_copy_path(year: 2026)
    assert_redirected_to people_leadership_ledger_path(year: 2026)
    assert_equal "No members copied from 2025. Everyone on the 2025 ledger is already on 2026.", flash[:notice]

    # One more row gives singular wording.
    create_member!(year: 2025, team: nil, team_name: "Ops Team", person: nil, handle: "Morgan",
                   start_date: Date.new(2025, 1, 1))
    post people_leadership_ledger_copy_path(year: 2026)
    assert_equal "1 member copied from 2025.", flash[:success]
  end

  test "copy reports failed rows in the flash and caps the listed names at 10" do
    tinsel = create_person("Tinsel")
    bad = create_member!(year: 2025, team: @cadre, person: tinsel, start_date: Date.new(2025, 1, 1))
    bad.update_columns(notes: "x" * (LeadershipMember::NOTES_LIMIT + 10))
    marmot = create_person("Marmot")
    create_member!(year: 2025, team: @delegation, person: marmot, start_date: Date.new(2025, 1, 1))
    sign_in_as(@admin)

    post people_leadership_ledger_copy_path(year: 2026)
    assert_redirected_to people_leadership_ledger_path(year: 2026)
    assert_equal "1 member copied from 2025. 1 could not be copied: Tinsel. Add them by hand.", flash[:success]

    # When nothing can be copied and some fail, use error flash and cap at 10 names + "and N more".
    11.times do |i|
      row = create_member!(year: 2025, team: nil, team_name: "Ops Team", person: nil,
                           handle: format("Failed%02d", i + 1), start_date: Date.new(2025, 1, 1))
      row.update_columns(notes: "x" * (LeadershipMember::NOTES_LIMIT + 10))
    end

    post people_leadership_ledger_copy_path(year: 2026)
    assert_redirected_to people_leadership_ledger_path(year: 2026)
    assert_match(/\ANo members copied from 2025\. 12 could not be copied: Tinsel, Failed01, .*, Failed09, and 2 more\. Add them by hand\.\z/,
                 flash[:error])
  end

  test "copy refuses a posted year other than the current year and copies nothing" do
    tinsel = create_person("Tinsel")
    create_member!(year: 2025, team: @cadre, person: tinsel, start_date: Date.new(2025, 1, 1))
    sign_in_as(@admin)

    assert_no_difference "LeadershipMember.where(year: 2026).count" do
      post people_leadership_ledger_copy_path(year: 2025)
    end
    assert_redirected_to people_leadership_ledger_path(year: 2026)
    assert_equal "No members copied. The year changed to 2026 after that page loaded, " \
                 "so check this ledger before copying.",
                 flash[:error]
  end

  test "copy is refused for a non-Admin with a writable team and copies nothing" do
    tinsel = create_person("Tinsel")
    create_member!(year: 2025, team: @cadre, person: tinsel, start_date: Date.new(2025, 1, 1))
    sign_in_as(@cadre_editor)

    assert_no_difference "LeadershipMember.count" do
      post people_leadership_ledger_copy_path(year: 2026)
    end
    assert_redirected_to people_leadership_ledger_path(year: 2026)
    assert_equal "Only an Admin may copy members from the previous year.", flash[:error]
  end

  test "copy is refused without a writable team and GET is not routed" do
    sign_in_as(@event_manager)

    post people_leadership_ledger_copy_path
    assert_redirected_to people_leadership_ledger_path(year: 2026)
    assert_predicate flash[:error], :present?

    assert_raises(ActionController::RoutingError) do
      Rails.application.routes.recognize_path("/people/leadership-ledger/copy", method: :get)
    end
  end

  test "former leadership namespace URL is no longer routed" do
    assert_raises(ActionController::RoutingError) do
      Rails.application.routes.recognize_path("/leadership/ledger", method: :get)
    end
  end

  # ==========================================================================
  # form_parts and suggest
  # ==========================================================================

  test "form_parts renders both frames, gates teams, keeps selected person and computes cycle dates" do
    team_member = create_person("CadreFolk")
    outsider = create_person("OutsideFolk")
    PersonTeam.create!(person_id: team_member.id, team_id: @cadre.id)
    sign_in_as(@cadre_editor)

    get people_leadership_ledger_form_parts_path(team_id: @cadre.id, person_id: outsider.id, year: 2025)

    assert_response :success
    assert_select "turbo-frame#leadership-member-ranger optgroup[label='Current Team Members'] option",
                  text: "CadreFolk"
    assert_select "turbo-frame#leadership-member-ranger optgroup[label=?] option[value='#{outsider.id}'][selected]",
                  People::LeadershipLedgerHelper::OTHER_RANGERS_GROUP, text: "OutsideFolk"
    assert_select "turbo-frame#leadership-member-cycle", text: /\(November 1, 2024 to August 24, 2025\)/
    assert_select "turbo-frame#leadership-member-ranger a, turbo-frame#leadership-member-ranger button", count: 0
    assert_select "turbo-frame#leadership-member-cycle a, turbo-frame#leadership-member-cycle button", count: 0

    # A team the reader may not write lists nobody.
    PersonTeam.create!(person_id: outsider.id, team_id: @delegation.id)
    get people_leadership_ledger_form_parts_path(team_id: @delegation.id, year: 1991)
    assert_select "turbo-frame#leadership-member-ranger optgroup", count: 0
    assert_select "turbo-frame#leadership-member-cycle", text: /\(November/, count: 0

    # Next year and non-numeric year omit dates.
    [Current.year + 1, "abc"].each do |bad_year|
      get people_leadership_ledger_form_parts_path(year: bad_year)
      assert_response :success
      assert_select "turbo-frame#leadership-member-cycle", text: /\(November/, count: 0
    end

    # Refused without a writable team.
    sign_in_as(@event_manager)
    get people_leadership_ledger_form_parts_path(team_id: @cadre.id)
    assert_redirected_to people_leadership_ledger_path(year: 2026)
  end

  test "suggest returns matching accounts of any status up to 8 and refuses with 403 or 401" do
    retired = create_person("WanderingStar", status: Person::RETIRED)
    prospective = create_person("WandaHopeful", status: Person::PROSPECTIVE)
    7.times { |i| create_person("Wandz#{i}") }
    json = { "Accept" => "application/json" }

    sign_in_as(@cadre_editor)
    get people_leadership_ledger_suggest_path(q: "w"), headers: json
    assert_response :success
    assert_empty response.parsed_body["items"]

    get people_leadership_ledger_suggest_path(q: "wand"), headers: json
    assert_response :success
    items = response.parsed_body["items"]
    assert_equal LeadershipLedger::LOOKUP_LIMIT, items.size
    wanda_item = items.find { |item| item["value"] == prospective.id.to_s }
    assert wanda_item, "prospective accounts should be included"
    assert_includes wanda_item["html"], Person::PROSPECTIVE
    star_item = items.find { |item| item["value"] == retired.id.to_s }
    assert star_item, "retired accounts should be included"
    assert_includes star_item["html"], Person::RETIRED

    # Event Management without a writable team gets 403 JSON.
    sign_in_as(@event_manager)
    get people_leadership_ledger_suggest_path(q: "wand"), headers: json
    assert_response :forbidden

    # Without Event Management gets 403 JSON.
    sign_in_as(@plain_ranger)
    get people_leadership_ledger_suggest_path(q: "wand"), headers: json
    assert_response :forbidden

    # Signed out gets 401.
    sign_out
    get people_leadership_ledger_suggest_path(q: "wand"), headers: json
    assert_response :unauthorized
  end

  private

  def create_member!(**attrs)
    defaults = {
      person: @event_manager,
      team: @cadre,
      year: 2026,
      role: LeadershipMember::ROLE_MEMBER,
      start_date: Date.new(2026, 1, 1),
      end_date: nil,
      year_round_contributor: false
    }
    LeadershipMember.create!(defaults.merge(attrs))
  end
end
