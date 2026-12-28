# frozen_string_literal: true

require "test_helper"

# The Shift Lead Report page: its gate, its shift picker, and the two flavours
# of report it renders.
class Scheduling::ShiftLeadControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include AuthorizationTestHelper
  include DomIdTestHelper
  include TimesheetAdminTestHelper # ensure_role / grant_role
  include TrainingSlotTestHelper
  include PersonTestFactory
  include ActiveSupport::Testing::TimeHelpers

  YEAR = 2025
  DENY_MESSAGE = "Event Management role required to read the Shift Lead Report."

  setup do
    # Half an hour into the shift below.
    travel_to Time.zone.local(YEAR, 8, 27, 12, 30, 0)
    Rails.cache.clear
    Current.reset

    @dirt = Position.create!(id: Position::DIRT, title: "Dirt", short_title: "Dirt",
                             type: Position::TYPE_FRONTLINE, active: true)
    @green_dot = Position.create!(id: Position::DIRT_GREEN_DOT, title: "Dirt - Green Dot",
                                  short_title: "GD", type: Position::TYPE_FRONTLINE,
                                  active: true, on_sl_report: true)
    @gd_training = Position.create!(id: Position::GREEN_DOT_TRAINING, title: "Green Dot Training",
                                    type: Position::TYPE_TRAINING, active: true)
    @troubleshooter = Position.create!(id: Position::TROUBLESHOOTER, title: "Troubleshooter",
                                       short_title: "TShoot", type: Position::TYPE_COMMAND,
                                       active: true, on_sl_report: true)
    @intercept = Position.create!(id: Position::INTERCEPT, title: "Intercept", short_title: "Int",
                                  type: Position::TYPE_FRONTLINE, active: true)

    @slot = create_slot(@dirt, begins: Time.zone.local(YEAR, 8, 27, 12, 0, 0),
                        ends: Time.zone.local(YEAR, 8, 27, 18, 0, 0), min: 1, max: 4)
    @other_year_slot = create_slot(@dirt, begins: Time.zone.local(2024, 8, 27, 12, 0, 0),
                                   ends: Time.zone.local(2024, 8, 27, 18, 0, 0))

    @admin = person(:auditor_ranger)
    @event_manager = person(:echelon_ranger)
    @outsider = person(:inactive_ranger)

    ensure_role(Role::ADMIN, "Admin")
    ensure_role(Role::EVENT_MANAGEMENT, "Event Management")
    ensure_role(Role::VC_INTERFACE, "Volunteer Coordinator")
    grant_role(@admin, Role::ADMIN)
    grant_role(@event_manager, Role::EVENT_MANAGEMENT)
    grant_role(@outsider, Role::VC_INTERFACE)

    Current.person = @admin
  end

  teardown do
    Current.reset
    Rails.cache.clear
    travel_back
  end

  # --- authorization ---

  test "an admin can read the report" do
    sign_in_as(@admin)
    get scheduling_shift_lead_path(year: YEAR)

    assert_response :success
  end

  test "event management can read the report" do
    sign_in_as(@event_manager)
    get scheduling_shift_lead_path(year: YEAR)

    assert_response :success
  end

  # The report carries gender, pronouns, vehicle standing and certifications for
  # a whole shift, so the gate stays exactly as narrow as upstream's.
  test "a role outside the gate is turned away" do
    sign_in_as(@outsider)
    get scheduling_shift_lead_path(year: YEAR)

    assert_redirected_to me_root_path
    assert_equal DENY_MESSAGE, flash[:error]
  end

  test "the live report is behind the same gate" do
    sign_in_as(@outsider)
    get scheduling_shift_lead_path(mode: "on-duty", year: YEAR)

    assert_redirected_to me_root_path
  end

  # --- the first view ---

  test "nothing is reported until a shift is picked" do
    sign_up(create_person("Dusty"), @slot)
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR)

    assert_response :success
    assert_select "select#slot_id"
    assert_select "table", false
    assert_no_match "Dusty", response.body
  end

  # The select is the page's only statement of which shift is on screen, so it
  # has to stay in sight and say so once one is picked.
  test "the shift select stays on the page and names the picked shift" do
    sign_up(create_person("Dusty"), @slot)
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR)
    assert_select "select#slot_id[aria-label='Shift Period'] option[selected]", false
    assert_select "a", text: "On Duty Now"
    # Nothing is reported yet, so there is nothing to filter, count or print.
    assert_select "#shift-lead-filters, #page-about", false

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)
    assert_select "select#slot_id option[selected]", text: /Aug 27 @ 12:00 - 18:00/
    assert_select "details select#slot_id", false
  end

  # The last two start just before a period turns and belong to the next one.
  test "the shift select names each shift's event period" do
    { [8, 20, 12] => 6, [8, 23, 23, 45] => 6.5, [9, 1, 23, 45] => 8.5 }.each do |date, hours|
      begins = Time.zone.local(YEAR, *date)
      create_slot(@dirt, begins:, ends: begins + hours.hours)
    end
    EventDate.create!(event_start: Time.zone.local(YEAR, 8, 24), event_end: Time.zone.local(YEAR, 9, 1, 23, 59),
                      pre_event_start: Time.zone.local(YEAR, 8, 1), post_event_end: Time.zone.local(YEAR, 9, 30),
                      pre_event_slot_start: Time.zone.local(YEAR, 8, 1),
                      pre_event_slot_end: Time.zone.local(YEAR, 8, 23))
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR)

    assert_equal ["Wed Aug 20 @ 12:00 - 18:00 (Afternoon · Pre-Event)",
                  "Sat Aug 23 @ 23:45 - 06:15 (Graveyard · Event Week)",
                  "Wed Aug 27 @ 12:00 - 18:00 (Afternoon · Event Week)",
                  "Mon Sep 1 @ 23:45 - 08:15 (Grave · Post-Event)"],
                 css_select("select#slot_id optgroup option").map(&:text)
  end

  test "a year with no event dates names the shift period alone" do
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR)

    assert_equal ["Wed Aug 27 @ 12:00 - 18:00 (Afternoon)"],
                 css_select("select#slot_id optgroup option").map(&:text)
  end

  test "the report bar is one row, ending in About This Report" do
    @slot.update!(min: 2, max: 2, signed_up: 0)
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    assert_equal ["On Duty Now", "Print", "1 Below Minimum", "Filters", "About This Report"],
                 css_select("#shift-lead-filters > div:first-child .btn")
                   .reject { |button| button.ancestors("dialog").any? }.map { |button| button.text.squish }
    assert_select "#shift-lead-filters > div > .ms-auto button", text: "About This Report"
  end

  test "the live report says when it was read and offers to read it again" do
    sign_in_as(@admin)

    get scheduling_shift_lead_path(mode: "on-duty", year: YEAR, years: "1")

    assert_select "#shift-lead-filters", text: /ON DUTY\s+as of Wed Aug 27 @ 12:30/
    assert_select "a", text: "Refresh On-Duty List"
    assert_select "select#slot_id option[selected]", false
  end

  # The select is on the live report too. Carrying the mode along with the shift
  # would answer every pick with the live report again.
  test "picking a shift leaves the live report" do
    sign_in_as(@admin)

    get scheduling_shift_lead_path(mode: "on-duty", year: YEAR)

    form = css_select("form:has(select#slot_id)").first
    assert_equal ["year"], form.css("input[type=hidden]").pluck("name")
  end

  test "a year with no dirt shifts says so" do
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: 2019)

    assert_response :success
    assert_select "select#slot_id", false
    assert_match "No dirt shifts were scheduled for 2019.", response.body
  end

  # --- the scheduled report ---

  test "picking a shift reports who signed up for it" do
    sign_up(create_person("Dusty"), @slot)
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    assert_response :success
    assert_select "option[selected][value=?]", @slot.id.to_s
    assert_select "h1", text: /Shift Lead Report/
    # The callsign opens the Ranger's page -- everyone through this gate may
    # read one.
    assert_select "th[scope=row] a", text: "Dusty"
    # Every roster is rendered twice, a table and a stack of blocks, so this
    # page has more chance than most of repeating an id.
    assert_unique_dom_ids
  end

  # Nine columns cannot be shown on a phone, so below lg the roster is a block
  # per Ranger instead. Both renderings ship on every request and carry the same
  # fields -- nothing on the phone is behind a tap or off the side of the page.
  test "each roster ships a phone rendering beside the table" do
    dusty = create_person("Dusty")
    dusty.update!(on_site: false)
    sign_up(dusty, @slot)
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    assert_select "#shift-lead-dirt .hidden.lg\\:block table"
    assert_select "#shift-lead-dirt .lg\\:hidden a", text: "Dusty"
    # The vehicle is always answered, never only the yesses: an answer shown only
    # when it is yes asks the reader to read meaning into a gap.
    assert_select "#shift-lead-dirt .lg\\:hidden li", text: /Vehicle\s+none/
  end

  test "the phone roster heads each position's Rangers with its full title and their count" do
    create_slot(@troubleshooter, begins: @slot.begins, ends: @slot.ends)
    create_green_dot("Verde")
    create_ranger("Dusty")
    create_ranger("Anvil")
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    assert_equal ["Dirt - Green Dot 1 scheduled", "Dirt 2 scheduled", "Troubleshooter UNSTAFFED"],
                 css_select("#shift-lead-dirt .lg\\:hidden h3").map { |heading| heading.text.squish }
    assert_equal [["Verde"], ["Anvil", "Dusty"]],
                 css_select("#shift-lead-dirt .lg\\:hidden ul").map { |list| list.css("a").map(&:text).sort }
    # The headings are the full titles, so the legend is left to the desktop.
    assert_select "#shift-lead-dirt details.max-lg\\:hidden"
  end

  test "a filtered phone heading counts the Rangers shown out of the position's own" do
    create_green_dot("Verde").update!(gender_identity: Gender::GENDER_CIS_FEMALE)
    create_ranger("Fern", gender: Gender::GENDER_CIS_FEMALE)
    create_ranger("Dusty")
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, gender: "F")

    assert_equal ["Dirt - Green Dot 1 scheduled", "Dirt 1 of 2 scheduled"],
                 css_select("#shift-lead-dirt .lg\\:hidden h3").map { |heading| heading.text.squish }
  end

  # Any other order mixes the positions, so a heading over them would be wrong.
  test "a sorted phone roster is one list, each Ranger naming their position" do
    create_green_dot("Verde")
    create_ranger("Dusty")
    create_ranger("Zephyr")
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, sort_dirt: "callsign")

    assert_select "#shift-lead-dirt .lg\\:hidden h3", false
    assert_equal ["Dirt", "GD", "Dirt"],
                 css_select("#shift-lead-dirt .lg\\:hidden li span.text-stone-emphasis").map(&:text)
    assert_select "#shift-lead-dirt details:not(.max-lg\\:hidden)"
  end

  test "a qualified Green Dot gets a chip and an untrained one does not" do
    verde = create_person("Verde")
    PersonPosition.create!(person: verde, position: @green_dot)
    training = create_slot(@gd_training, begins: Time.zone.local(YEAR, 7, 1, 9, 0, 0),
                           ends: Time.zone.local(YEAR, 7, 1, 17, 0, 0))
    TraineeStatus.create!(person_id: verde.id, slot_id: training.id, status: TraineeStatus::STATUS_PASSED)

    untrained = create_person("Hopeful")
    PersonPosition.create!(person: untrained, position: @green_dot)

    gd_slot = create_slot(@green_dot, begins: @slot.begins, ends: @slot.ends)
    sign_up(verde, gd_slot)
    sign_up(untrained, gd_slot)

    sign_in_as(@admin)
    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    assert_response :success
    # Exactly one GD chip on the roster -- Verde's. The legend carries a second
    # one as an example, so the count is scoped to the table.
    assert_select "th[scope=row] span.badge-success", text: "GD", count: 1
    # Both callsigns are on the roster, so the absence above is about the chip
    # and not about Hopeful having been filtered out of the report.
    assert_select "th[scope=row] a", text: "Hopeful"
    assert_select "th[scope=row] a", text: "Verde"
  end

  test "a Troubleshooter who is not running the shift gets a chip" do
    wrench = create_person("Wrench")
    PersonPosition.create!(person: wrench, position: @troubleshooter)
    sign_up(wrench, @slot)
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    assert_select "th[scope=row] span.badge-secondary", text: "TS", count: 1
  end

  test "a Ranger who is not marked on site is flagged" do
    dusty = create_person("Dusty")
    dusty.update!(on_site: false)
    sign_up(dusty, @slot)
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    assert_select "th[scope=row] i.fa-moon.text-secondary"
    assert_match "Not marked as being on site.", response.body
  end

  test "a shift short of its minimum is called out with what it has" do
    @slot.update!(min: 3, max: 3, signed_up: 1)
    sign_up(create_person("Dusty"), @slot)
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    assert_select "#shift-lead-below-min th[scope=row]", text: "Dirt"
    # Pinned to their columns: a bare "some td reads 1" would still pass with the
    # have and need cells swapped, and an under-staffed position would then read
    # as over-staffed.
    assert_select "#shift-lead-below-min thead th:nth-of-type(3)", text: "Signed Up"
    assert_select "#shift-lead-below-min thead th:nth-of-type(4)", text: "Needed"
    assert_select "#shift-lead-below-min tbody tr td:nth-of-type(2)", text: "1"
    assert_select "#shift-lead-below-min tbody tr td:nth-of-type(3)", text: "3"
  end

  test "a shift no one has signed up for says none rather than a bare zero" do
    @slot.update!(min: 2, max: 2, signed_up: 0)
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    assert_select "#shift-lead-below-min tbody tr td:nth-of-type(2) span.text-error", text: "none"
    assert_select "#shift-lead-below-min tbody tr td:nth-of-type(3)", text: "2"
  end

  # The count is the alarm and it never hides; the list behind it waits in a
  # slide-out, because open it measured ~500px and pushed the first Ranger off a
  # phone.
  test "the shortfall count is a button that opens the list" do
    @slot.update!(min: 2, max: 2, signed_up: 0)
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    assert_select "#shift-lead-filters button[aria-controls=shift-lead-below-min]" \
                  "[data-action='dialog#open']", text: "1 Below Minimum"
    assert_select "dialog#shift-lead-below-min:not([open]) h3", text: "1 Position Below Minimum"
  end

  test "About This Report opens from the report bar" do
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    assert_select "button[aria-controls=page-about]", text: "About This Report"
    assert_select "dialog#page-about:not([open]) dl.instruction-list dt", minimum: 5
  end

  test "About This Report spells out the held positions the roster shows, and no others" do
    wrench = create_person("Wrench")
    PersonPosition.create!(person: wrench, position: @troubleshooter)
    # Nobody here holds this one, though it shares the abbreviation.
    Position.create!(title: "Retired Troubleshooter", short_title: "TShoot", type: Position::TYPE_COMMAND,
                     active: false, on_sl_report: true)
    # Held, but with no abbreviation to spell out, and printed like the one after it.
    PersonPosition.create!(person: wrench, position: Position.create!(
      title: "OOD", type: Position::TYPE_COMMAND, active: true, on_sl_report: true
    ))
    Position.create!(title: "Officer of the Day", short_title: "OOD", type: Position::TYPE_COMMAND,
                     active: true, on_sl_report: true)
    sign_up(wrench, @slot)
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    assert_equal ["TShoot: Troubleshooter"], css_select("#page-about li").map { |item| item.text.strip }
  end

  # On duty is on site, so no moon icon; no sign-ups, so no Availability.
  test "About This Report leaves out what the live report never shows" do
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)
    assert_select "#page-about dt", text: /moon icon|Availability/, count: 2

    get scheduling_shift_lead_path(mode: "on-duty", year: YEAR)
    assert_select "#page-about dt", text: /UNSTAFFED/
    assert_select "#page-about dt", text: /moon icon|Availability/, count: 0
  end

  test "a fully staffed shift says so" do
    @slot.update!(min: 1, signed_up: 1)
    sign_up(create_person("Dusty"), @slot)
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    assert_select "#shift-lead-filters span.text-success", text: "0 Below Minimum"
    assert_select "#shift-lead-below-min", false
  end

  # --- the live report ---

  # Signing up for the shift running now is not the same as being on it.
  test "the live report lists whoever is signed in, not whoever signed up" do
    Timesheet.create!(person: create_person("Standing"), position: @dirt,
                      on_duty: Time.zone.local(YEAR, 8, 27, 11, 0, 0),
                      additional_notes: "signed in for the test")
    sign_up(create_person("Absentee"), @slot)
    sign_in_as(@admin)

    get scheduling_shift_lead_path(mode: "on-duty", year: YEAR)

    assert_response :success
    assert_select "th[scope=row] a", text: "Standing"
    assert_no_match "Absentee", response.body
    assert_select "th", text: "On Duty"
    assert_select "th", text: "Duration"
    assert_select "th", text: "Availability", count: 0
  end

  test "the scheduled report names the shift's own columns" do
    sign_up(create_person("Dusty"), @slot)
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    assert_select "th", text: "Availability"
    assert_select "th", text: "On Duty", count: 0
  end

  # --- what may be asked about ---

  # Upstream posts the window itself, so any caller can ask for a report over
  # any window at all. Here the only windows are the ones the picker offers.
  test "a shift from another year cannot be picked" do
    sign_up(create_person("Dusty"), @other_year_slot)
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @other_year_slot.id)

    assert_response :success
    assert_select "table", false
    assert_no_match "Dusty", response.body
  end

  test "a slot id that is not a shift at all reports nothing" do
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: 0)

    assert_response :success
    assert_select "table", false
  end

  # A bracketed parameter arrives as an Array or as Parameters, neither of which
  # is blank and neither of which answers to_i.
  test "a bracketed slot id is refused rather than raising" do
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR), params: { slot_id: [@slot.id.to_s] }
    assert_response :success

    get scheduling_shift_lead_path(year: YEAR), params: { slot_id: { a: "1" } }
    assert_response :success
    assert_select "table", false
  end

  # The year selector submits its own bare GET, so whatever the page is
  # reporting on has to ride along as hidden fields or changing the year throws
  # it away and lands the reader back on the empty picker.
  test "the year selector carries the picked shift with it" do
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    assert_select "form input[type=hidden][name=slot_id][value=?]", @slot.id.to_s, minimum: 1
  end

  test "the year selector carries the live mode with it" do
    sign_in_as(@admin)

    get scheduling_shift_lead_path(mode: "on-duty", year: YEAR)

    assert_select "form input[type=hidden][name=mode][value=on-duty]", minimum: 1
    assert_select "form input[type=hidden][name=slot_id]", false
  end

  # --- the print sheet ---

  # `authorize_role` on this controller carries no `only:`, so the print action
  # is behind the same gate without any second declaration. Asserted rather than
  # assumed, because that is exactly the kind of coverage a later `only:` would
  # silently remove.
  test "the print sheet is behind the same gate" do
    sign_in_as(@outsider)

    get scheduling_shift_lead_print_path(year: YEAR, slot_id: @slot.id)

    assert_redirected_to me_root_path
    assert_equal DENY_MESSAGE, flash[:error]
  end

  test "the print sheet puts the picked shift's roster on paper" do
    sign_up(create_person("Dusty"), @slot)
    sign_in_as(@admin)

    get scheduling_shift_lead_print_path(year: YEAR, slot_id: @slot.id)

    assert_response :success
    assert_select "section.shift-lead-sheet"
    assert_select "h1.sheet-shift", text: "SCHEDULED Wednesday, August 27, 2025 @ 12:00"
    # When it was printed, not who printed it, beside the document's title. The
    # sections count their own people; the masthead does not.
    assert_equal ["Black Rock Rangers · Shift Lead Report", "Printed Wednesday, August 27, 2025 @ 12:30"],
                 css_select(".sheet-topline span").map(&:text)
    assert_select ".shift-lead-sheet > header", text: /person|people/, count: 0
    assert_select "td span.sheet-callsign", text: "Dusty"
    assert_select ".sheet-legend-title", text: "Decoder Ring"
    # Neither the headline numbers nor the short-staffed list, which the slot's
    # minimum of one would otherwise put here.
    assert_no_match(/Below Minimum/, response.body)
  end

  # The sheet is the page: no navbar, no sidebar, and no picker to change what
  # it is reporting on.
  test "the print sheet renders through the chrome-free layout" do
    sign_up(create_person("Dusty"), @slot)
    sign_in_as(@admin)

    get scheduling_shift_lead_print_path(year: YEAR, slot_id: @slot.id)

    assert_select "#sidebar-drawer", false
    assert_select "select#slot_id", false
  end

  # A named @page rule, never the bare one in layouts/print -- that one reaches
  # every print view in the app, including the sign-up sheet, which carries no
  # page numbers on purpose.
  test "the print sheet emits its page rules on a named rule" do
    sign_up(create_person("Dusty"), @slot)
    sign_in_as(@admin)

    get scheduling_shift_lead_print_path(year: YEAR, slot_id: @slot.id)

    assert_match "@page shift-lead-sheet", response.body
    assert_match "size: letter portrait", response.body
  end

  test "the print sheet reports whoever is on duty when asked for the live one" do
    Timesheet.create!(person: create_person("Standing"), position: @dirt,
                      on_duty: Time.zone.local(YEAR, 8, 27, 11, 0, 0),
                      additional_notes: "signed in for the test")
    sign_in_as(@admin)

    # Another year in the picker does not change when the live report is about.
    get scheduling_shift_lead_print_path(mode: "on-duty", year: 2024)

    assert_response :success
    assert_select "h1.sheet-shift", text: "ON DUTY Wednesday, August 27, 2025 @ 12:30"
    assert_select "td span.sheet-callsign", text: "Standing"
    assert_select "th", text: "On Duty"
  end

  # A blank sheet is not a document.
  test "printing with nothing picked goes back to the picker" do
    sign_in_as(@admin)

    get scheduling_shift_lead_print_path(year: YEAR)

    assert_redirected_to scheduling_shift_lead_path(year: YEAR)
  end

  test "the report links to its own print sheet, carrying what it is showing" do
    sign_up(create_person("Dusty"), @slot)
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    assert_select "a[href=?]", scheduling_shift_lead_print_path(year: YEAR, slot_id: @slot.id)
  end

  # --- filtering ---

  # Every filter narrows the three rosters and nothing else. The Green Dot
  # counts and the shortfall list describe the shift, not the reader's current
  # view of it: a position is short whether or not the reader is looking at
  # Green Dots.
  test "a filter narrows the rosters but not the Green Dot counts" do
    create_green_dot("Verde")
    create_green_dot("Olive").update!(gender_identity: Gender::GENDER_CIS_FEMALE)
    create_ranger("Veteran", years: [2015, 2016, 2017, 2018, 2019, 2020])
    create_ranger("Sophomore", years: [2024])
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, years: "5")

    assert_response :success
    assert_select "#shift-lead-dirt th[scope=row] a", text: "Veteran"
    assert_select "#shift-lead-dirt th[scope=row] a", text: "Sophomore", count: 0
    assert_select "#shift-lead-dirt th[scope=row] a", text: "Verde", count: 0
    # A badge each, the bullets outside them, on this section alone.
    assert_equal ["1 of 4 scheduled", "2 Total Green Dots", "1 Female Green Dot"],
                 css_select("#shift-lead-dirt [role=heading] .badge").map(&:text)
    assert_select "#shift-lead-dirt [role=heading]",
                  text: "Deployable Rangers 1 of 4 scheduled · 2 Total Green Dots · 1 Female Green Dot"
    assert_select "[role=heading] .badge", text: /Green Dot/, count: 2
  end

  test "the gender filter offers only the codes the roster holds" do
    create_ranger("Fern", gender: Gender::GENDER_CIS_FEMALE)
    create_ranger("Morris", gender: Gender::GENDER_MALE)
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, gender: "F")

    assert_select "#shift-lead-dirt th[scope=row] a", text: "Fern"
    assert_select "#shift-lead-dirt th[scope=row] a", text: "Morris", count: 0
    assert_select "select[name=gender] option[value=F]", text: "F (1)"
    assert_select "select[name=gender] option[value=NB]", count: 0
  end

  # One control for the protocol and the insurance, because they answer one question.
  test "the vehicle filter reaches the protocol, the insurance and the blacklist" do
    create_ranger("Hauler", motorpool: true, insurance: true)
    create_ranger("Signer", motorpool: true)
    create_ranger("Banned", motorpool: true, blacklisted: true)
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, vehicle: "both")
    assert_select "#shift-lead-dirt th[scope=row] a", text: "Hauler"
    assert_select "#shift-lead-dirt th[scope=row] a", text: "Signer", count: 0

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, vehicle: "blacklisted")
    assert_select "#shift-lead-dirt th[scope=row] a", text: "Banned"
    assert_select "#shift-lead-dirt th[scope=row] a", text: "Hauler", count: 0
  end

  # The option label and the filter value are the position's FULL title: the
  # roster column abbreviates because it is narrow, but a select is where the
  # reader chooses rather than reads, and "GDLead" needs the decoder ring.
  test "the position filter is named and matched by the full title" do
    create_ranger("Dusty")
    wrench = create_person("Wrench")
    PersonPosition.create!(person: wrench, position: @troubleshooter)
    sign_up(wrench, create_slot(@troubleshooter, begins: @slot.begins, ends: @slot.ends))
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, position: "Troubleshooter")

    assert_select "th[scope=row] a", text: "Wrench"
    assert_select "th[scope=row] a", text: "Dusty", count: 0
    assert_select "select[name=position] option[value=?]", "Troubleshooter", text: "Troubleshooter (1)"
    # The short title is what the roster column prints, and only that.
    assert_select "select[name=position] option[value=TShoot]", count: 0
    assert_select "#shift-lead-filters", text: /Position: Troubleshooter/
  end

  # A position lives on exactly one roster, so the other two could only ever say
  # "0 of N -- no one matches". Two panels of noise around the one answer.
  test "filtering by position collapses the page to that position's roster" do
    create_ranger("Dusty")
    wrench = create_person("Wrench")
    PersonPosition.create!(person: wrench, position: @troubleshooter)
    sign_up(wrench, create_slot(@troubleshooter, begins: @slot.begins, ends: @slot.ends))
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, position: "Troubleshooter")

    assert_select "#shift-lead-dirt"
    assert_select "#shift-lead-command", false
    assert_select "#shift-lead-special", false
  end

  # Chosen by where the position lives in the unfiltered report, not by which
  # list still has rows -- a second filter can empty every one of them, and the
  # reader still needs to see which roster they were asking about.
  test "the position's roster is still shown when another filter empties it" do
    # Fern makes F a gender the report holds, so the filter survives validation;
    # Wrench is the only Troubleshooter and is not F, so their roster empties.
    create_ranger("Fern", gender: Gender::GENDER_CIS_FEMALE)
    wrench = create_person("Wrench")
    wrench.update!(gender_identity: Gender::GENDER_MALE)
    PersonPosition.create!(person: wrench, position: @troubleshooter)
    sign_up(wrench, create_slot(@troubleshooter, begins: @slot.begins, ends: @slot.ends))
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id,
                                         position: "Troubleshooter", gender: "F")

    assert_select "#shift-lead-dirt", text: /No one on this roster matches the current filters/
    assert_select "#shift-lead-special", false
  end

  test "all three rosters are shown, in order, when no position is chosen" do
    create_ranger("Dusty")
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    assert_equal %w[shift-lead-dirt shift-lead-special shift-lead-command],
                 css_select("#shift-lead-dirt, #shift-lead-special, #shift-lead-command").pluck("id")
    assert_select "#shift-lead-dirt [role=heading]", text: /Deployable Rangers/
    assert_select "#shift-lead-special [role=heading]", text: /Special Teams/
    assert_select "#shift-lead-command [role=heading]", text: /Admin and Staff Rangers/
  end

  # --- unstaffed positions and the legends ---

  test "an unstaffed position closes its roster, in the table and on a phone" do
    create_slot(@troubleshooter, begins: @slot.begins, ends: @slot.ends)
    create_ranger("Dusty")
    create_ranger("Anvil")
    sign_in_as(@admin)

    # Under a sort too: Troubleshooter stays last whatever orders the Rangers.
    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, sort_dirt: "callsign")

    assert_select "#shift-lead-dirt tbody tr", count: 3
    assert_select "#shift-lead-dirt tbody tr:last-child td:first-child", text: "TShoot"
    assert_select "#shift-lead-dirt tbody tr:last-child span.badge-warning", text: "UNSTAFFED"
    assert_select "#shift-lead-dirt .lg\\:hidden > h3:last-child", text: /Troubleshooter\s+UNSTAFFED/
  end

  test "a section with no sign-ups at all still lists its unstaffed positions" do
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    assert_select "#shift-lead-dirt tbody tr", count: 1, text: /Dirt\s*UNSTAFFED/
    assert_select "#shift-lead-command", text: /No one has signed up/
  end

  # A filter asks which Rangers match, and an unstaffed position has none.
  test "a filter leaves the unstaffed positions out" do
    create_slot(@troubleshooter, begins: @slot.begins, ends: @slot.ends)
    create_ranger("Dusty", years: [2024])
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, years: "1")

    assert_select "#shift-lead-dirt th[scope=row] a", text: "Dusty"
    assert_select "#shift-lead-dirt span.badge-warning", text: "UNSTAFFED", count: 0
  end

  test "each section carries a legend of its own positions, staffed or not" do
    create_slot(@troubleshooter, begins: @slot.begins, ends: @slot.ends)
    create_slot(@intercept, begins: @slot.begins, ends: @slot.ends)
    create_green_dot("Verde")
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    # "Dirt" is its own short title, so it is not said twice.
    assert_equal ["Dirt", "GD: Dirt - Green Dot", "TShoot: Troubleshooter"],
                 css_select("#shift-lead-dirt details li").map { |item| item.text.strip }
    assert_equal ["Int: Intercept"], css_select("#shift-lead-special details li").map { |item| item.text.strip }
    assert_select "#shift-lead-command details", false
  end

  test "a filtered roster's legend lists only the positions still showing" do
    create_slot(@troubleshooter, begins: @slot.begins, ends: @slot.ends)
    create_ranger("Fern", gender: Gender::GENDER_CIS_FEMALE)
    create_green_dot("Verde")
    sign_up(create_person("Spoke"), create_slot(@intercept, begins: @slot.begins, ends: @slot.ends))
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, gender: "F")
    assert_equal ["Dirt"], css_select("#shift-lead-dirt details li").map { |item| item.text.strip }
    assert_select "#shift-lead-special", text: /No one on this roster matches/
    assert_select "#shift-lead-special details", false

    get scheduling_shift_lead_print_path(year: YEAR, slot_id: @slot.id, gender: "F")
    assert_equal ["Dirt"], css_select("dl.sheet-positions dt").map(&:text)
  end

  # Its row already spells it out. The sort control stays, legend or no legend.
  test "a position with no short title is left out of the legends" do
    @intercept.update!(short_title: nil)
    slot = create_slot(@intercept, begins: @slot.begins, ends: @slot.ends)
    2.times { |index| sign_up(create_person("Spoke#{index}"), slot) }
    create_ranger("Dusty")
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)
    assert_equal ["Dirt"], css_select("#shift-lead-dirt details li").map { |item| item.text.strip }
    assert_select "#shift-lead-special td", text: "Intercept", count: 2
    assert_select "#shift-lead-special details", false
    assert_select "#shift-lead-special label", text: /Sort By/

    get scheduling_shift_lead_print_path(year: YEAR, slot_id: @slot.id)
    assert_equal ["Dirt"], css_select("dl.sheet-positions dt").map(&:text)
  end

  test "every roster's columns have the same widths" do
    create_slot(@troubleshooter, begins: @slot.begins, ends: @slot.ends)
    create_slot(@intercept, begins: @slot.begins, ends: @slot.ends)
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    dirt, special = %w[dirt special].map do |section|
      css_select("#shift-lead-#{section} table.table-fixed thead th").map { |th| th["class"] }
    end
    assert_equal 8, dirt.size
    assert_equal dirt, special
  end

  test "the print sheet counts the Green Dots in the deployable roster's band" do
    create_green_dot("Verde")
    sign_up(create_person("Spoke"), create_slot(@intercept, begins: @slot.begins, ends: @slot.ends))
    sign_in_as(@admin)

    get scheduling_shift_lead_print_path(year: YEAR, slot_id: @slot.id)

    assert_equal ["Deployable Rangers — 1 person scheduled · 1 Total Green Dot · 0 Female Green Dots",
                  "Special Teams — 1 person scheduled", "Admin and Staff Rangers — none"],
                 css_select(".shift-lead-sheet [role=heading]").map { |band| band.text.strip }
  end

  test "the live print sheet leaves out the moon icon it never draws" do
    sign_in_as(@admin)

    get scheduling_shift_lead_print_path(year: YEAR, slot_id: @slot.id)
    assert_select ".sheet-legend i.fa-moon", count: 1

    get scheduling_shift_lead_print_path(mode: "on-duty", year: YEAR)
    assert_select ".sheet-legend i.fa-moon", count: 0
  end

  test "the print sheet marks the unstaffed positions and prints each legend" do
    create_slot(@troubleshooter, begins: @slot.begins, ends: @slot.ends)
    create_ranger("Dusty")
    sign_in_as(@admin)

    get scheduling_shift_lead_print_path(year: YEAR, slot_id: @slot.id)

    assert_select "table.sheet-roster tbody tr:last-child", text: /TShoot\s*UNSTAFFED/
    # "Dirt" is its own short title, so it is not said twice.
    assert_equal [["Dirt"], ["TShoot", "Troubleshooter"]],
                 css_select("dl.sheet-positions > div").map { |row| row.element_children.map(&:text) }
  end

  # --- the availability column ---

  # The picked shift runs 12:00 to 18:00.
  test "the availability column says how much of the shift period a sign-up covers" do
    create_ranger("Anvil")
    { "Bolt" => [9, 15.75], "Cog" => [14, 20.25], "Dowel" => [13, 16.5] }.each do |callsign, (begins, ends)|
      midnight = @slot.begins.beginning_of_day
      sign_up(create_person(callsign),
              create_slot(@dirt, begins: midnight + begins.hours, ends: midnight + ends.hours))
    end
    sign_in_as(@admin)
    expected = ["full shift", "< 15:45", "> 20:15", "13:00 - 16:30"]

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, sort_dirt: "callsign")
    assert_equal expected, css_select("#shift-lead-dirt tbody td:last-child").map { |cell| cell.text.strip }
    assert_select "#shift-lead-dirt td span.badge-success", text: "full shift", count: 1
    phone = css_select("#shift-lead-dirt .lg\\:hidden").text
    expected.each { |text| assert_includes phone, text }

    get scheduling_shift_lead_print_path(year: YEAR, slot_id: @slot.id, sort_dirt: "callsign")
    assert_equal expected, css_select("table.sheet-roster tbody td:last-child").map { |cell| cell.text.strip }
  end

  # --- the vehicle column ---

  test "the vehicle column says the most a Ranger may take out" do
    create_ranger("Anyrig", motorpool: true, insurance: true)
    create_ranger("Banned", motorpool: true, blacklisted: true)
    create_ranger("Cart", motorpool: true)
    create_ranger("Walker")
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, sort_dirt: "callsign")
    assert_equal %w[ANY BL GTR none],
                 css_select("#shift-lead-dirt tbody tr td:nth-child(6)").map { |cell| cell.text.strip }

    get scheduling_shift_lead_print_path(year: YEAR, slot_id: @slot.id, sort_dirt: "callsign")
    assert_equal %w[ANY BL GTR none],
                 css_select("table.sheet-roster tbody tr td:nth-child(6)").map { |cell| cell.text.strip }
  end

  test "the shift start filter narrows to one sign-up window" do
    create_ranger("Noon")
    early_slot = create_slot(@green_dot, begins: Time.zone.local(YEAR, 8, 27, 11, 0, 0),
                             ends: Time.zone.local(YEAR, 8, 27, 17, 0, 0))
    sign_up(create_person("Early"), early_slot)
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, start_time: "11:00")

    assert_select "#shift-lead-dirt th[scope=row] a", text: "Early"
    assert_select "#shift-lead-dirt th[scope=row] a", text: "Noon", count: 0
  end

  # There is no sign-up to have a start time on the live report, so the filter
  # is forced off rather than silently emptying every roster.
  test "the shift start filter is not offered on the live report" do
    Timesheet.create!(person: create_person("Standing"), position: @dirt,
                      on_duty: Time.zone.local(YEAR, 8, 27, 11, 0, 0),
                      additional_notes: "signed in for the test")
    sign_in_as(@admin)

    get scheduling_shift_lead_path(mode: "on-duty", year: YEAR, start_time: "11:45")

    assert_response :success
    assert_select "select[name=start_time]", false
    assert_select "th[scope=row] a", text: "Standing"
    # The roster surviving is not enough on its own -- an on-duty row carries no
    # `begins`, so a start_time that got through would match nothing and empty
    # it. Assert the filter was dropped rather than applied: no chip claims to
    # be narrowing, and the URLs the page builds carry no start_time.
    assert_select "#shift-lead-filters a[aria-label*=?]", "Shift Start", count: 0
    assert_select "a[href*=start_time]", count: 0
  end

  # A stale bookmark naming a position no one is standing would otherwise empty
  # every roster while its chip claimed to be narrowing something.
  test "a filter value the roster does not hold is ignored" do
    create_ranger("Dusty")
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, position: "NoSuchPosition")

    assert_select "#shift-lead-dirt th[scope=row] a", text: "Dusty"
    assert_select "#shift-lead-filters a[aria-label^=?]", "Remove filter", count: 0
  end

  # A roster filtered down to no one and a roster no one signed up for want
  # different things done about them, so they do not share a message.
  test "a roster filtered to no one says so rather than claiming it is empty" do
    create_ranger("Sophomore", years: [2024])
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, years: "10")

    assert_select "#shift-lead-dirt", text: /No one on this roster matches the current filters/
    assert_select "#shift-lead-dirt", text: /No one has signed up/, count: 0
    assert_select "#shift-lead-dirt", text: /0 of 1/
  end

  # Chips, clear-all and the Print button all rebuild the URL, and every one of
  # them has to carry the shift, the year and any sort or the reader lands back
  # on the empty picker in default order.
  test "removing a chip keeps the shift and the sorts" do
    create_ranger("Dusty", years: [2024])
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, years: "1",
                                         gender: "F", sort_dirt: "callsign")

    assert_select "#shift-lead-filters a[aria-label=?]", "Remove filter: Years: 1 or more years" do |links|
      url = links.first["href"]
      assert_includes url, "slot_id=#{@slot.id}"
      assert_includes url, "year=#{YEAR}"
      assert_includes url, "sort_dirt=callsign"
      assert_not_includes url, "years="
    end
  end

  # --- sorting ---

  test "each roster carries its own sort and they do not disturb each other" do
    create_green_dot("Zephyr")
    create_ranger("Anvil")
    int_slot = create_slot(@intercept, begins: @slot.begins, ends: @slot.ends)
    # Different years, so Special Teams' own order is years-descending and a
    # callsign sort leaking across from the dirt roster would reverse it.
    { "Wrench" => [2015, 2016, 2017], "Spanner" => [2024] }.each do |callsign, years|
      person = create_person(callsign, years: years)
      sign_up(person, int_slot)
    end
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, sort_dirt: "callsign")

    assert_response :success
    assert_select "select#sort_dirt option[selected][value=callsign]"
    # The other roster keeps the report's own order: one control, one roster.
    assert_select "select#sort_special option[selected][value=default]"
    assert_equal ["Anvil", "Zephyr"], roster_callsigns("#shift-lead-dirt")
    assert_equal ["Wrench", "Spanner"], roster_callsigns("#shift-lead-special")
  end

  # Greenie is on the Green Dot slot, so the report's own order puts them FIRST
  # (position title descending, "GD" after "Dirt") despite having the fewest
  # years. Without that the default order is already years-descending and this
  # assertion would pass with the sort deleted.
  test "sorting by years puts the most experienced first" do
    create_green_dot("Greenie", years: [2024])
    create_ranger("Salt", years: [2015, 2016, 2017])
    create_ranger("Middle", years: [2020, 2021])
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)
    assert_equal ["Greenie", "Salt", "Middle"], roster_callsigns("#shift-lead-dirt"),
                 "the report's own order should differ from the years order, or this proves nothing"

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, sort_dirt: "years")

    assert_equal ["Salt", "Middle", "Greenie"], roster_callsigns("#shift-lead-dirt")
  end

  test "sorting by callsign overrides the report's position order" do
    create_green_dot("Zephyr")
    create_ranger("Anvil")
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)
    assert_equal ["Zephyr", "Anvil"], roster_callsigns("#shift-lead-dirt")

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, sort_dirt: "callsign")

    assert_equal ["Anvil", "Zephyr"], roster_callsigns("#shift-lead-dirt")
  end

  # Blank genders last rather than first: an unstated gender is the absence of
  # the thing being sorted on, not the lowest value of it.
  test "sorting by gender puts the unstated ones last" do
    create_ranger("Anvil", gender: Gender::GENDER_MALE)
    create_ranger("Bramble")
    create_ranger("Cinder", gender: Gender::GENDER_CIS_FEMALE)
    sign_in_as(@admin)

    # All three share a position, a start time and no years, so the report falls
    # through to callsign ascending -- which the gender order must differ from,
    # or the assertion below would hold with the sort branch deleted.
    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)
    assert_equal ["Anvil", "Bramble", "Cinder"], roster_callsigns("#shift-lead-dirt")

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, sort_dirt: "gender")

    assert_equal ["Cinder", "Anvil", "Bramble"], roster_callsigns("#shift-lead-dirt")
  end

  # The default is the report's own order, so naming it in the URL says nothing
  # and would put three dead parameters on every chip and the Print button.
  test "a roster left in its default order is not named in the URL" do
    create_ranger("Dusty")
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, sort_dirt: "callsign")

    assert_select "a[href*=?]", "sort_dirt=callsign"
    assert_select "a[href*=?]", "sort_command", count: 0
    # "all" is the filter bar's sentinel and is not a sort; an unset sort is the
    # report's own order.
    assert_select "a[href*=?]", "sort_dirt=all", count: 0
  end

  test "the print sheet carries the filters and names them on the paper" do
    create_ranger("Veteran", years: [2015, 2016, 2017, 2018, 2019, 2020])
    create_ranger("Sophomore", years: [2024])
    sign_in_as(@admin)

    get scheduling_shift_lead_print_path(year: YEAR, slot_id: @slot.id, years: "5")

    assert_response :success
    assert_select "td span.sheet-callsign", text: "Veteran"
    assert_select "td span.sheet-callsign", text: "Sophomore", count: 0
    # A sheet quietly holding fewer people than the shift does would be the
    # worst kind of wrong, so it says what was left out.
    assert_select ".sheet-filters", text: /Years: 5 or more years/
  end

  # `?mode[x]=1` hands the page an ActionController::Parameters that survives
  # `.presence` and then raises UnfilteredParameters the moment a route helper
  # calls to_query on it. The sibling slot_id parameter is hardened the same way.
  test "a bracketed mode parameter is refused rather than raising" do
    create_ranger("Dusty")
    sign_in_as(@admin)

    get "/scheduling/shift-lead?year=#{YEAR}&slot_id=#{@slot.id}&mode%5Bx%5D=1"
    assert_response :success

    get "/scheduling/shift-lead?year=#{YEAR}&slot_id=#{@slot.id}&mode%5B%5D=on-duty"
    assert_response :success
    # Whatever the query string said, only the resolved mode reaches a URL.
    assert_select "a[href*=?]", "mode=%5B", count: 0
  end

  # Below lg there is no column heading to say what "GTR" or "none" answers.
  test "the phone roster names the vehicle answer" do
    create_ranger("Signer", motorpool: true)
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    assert_select "#shift-lead-dirt .lg\\:hidden li", text: /Vehicle\s+GTR/
  end

  # A shift no one signed up for is not a filter miss, and blaming the filters
  # sends the reader hunting for one to clear that was never set.
  test "an empty shift is not reported as a filter miss" do
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)

    assert_select "#shift-lead-filters", text: /No one has signed up for this shift/
    assert_select "#shift-lead-filters", text: /current filters/, count: 0
  end

  # A count has to promise the roster the choice delivers. Counting against the
  # whole report instead advertises a number the other filters have already
  # taken away.
  test "filter counts are taken against the other filters in force" do
    create_ranger("Fern", gender: Gender::GENDER_CIS_FEMALE, years: [2024])
    create_ranger("Salt", gender: Gender::GENDER_MALE, years: [2015, 2016, 2017, 2018, 2019])
    sign_in_as(@admin)

    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id)
    assert_select "select[name=gender] option", text: "F (1)"

    # Fern has one year, so under "5 or more" the F option can only deliver
    # no one -- and an option that can only return an empty roster is not shown.
    get scheduling_shift_lead_path(year: YEAR, slot_id: @slot.id, years: "5")
    assert_select "select[name=gender] option", text: "F (1)", count: 0
    assert_select "select[name=gender] option", text: "M (1)"
  end

  # All three rosters share an identical header, so a continuation
  # sheet is unattributable unless the roster's name repeats with the thead.
  test "the print sheet repeats each roster's name inside its table head" do
    create_ranger("Dusty")
    sign_in_as(@admin)

    get scheduling_shift_lead_print_path(year: YEAR, slot_id: @slot.id)

    assert_select "thead tr.sheet-running-head th", text: /Deployable Rangers/
  end

  test "the print sheet's return link carries the filters and sorts back" do
    create_ranger("Fern", gender: Gender::GENDER_CIS_FEMALE)
    sign_in_as(@admin)

    get scheduling_shift_lead_print_path(year: YEAR, slot_id: @slot.id,
                                               gender: "F", sort_dirt: "callsign")

    assert_select "a[href*=?]", "gender=F"
    assert_select "a[href*=?]", "sort_dirt=callsign"
  end

  private

  def sign_up(person, slot) = PersonSlot.create!(person:, slot:)

  # One signed-up Ranger on @slot, with whatever the test needs to filter on.
  # A Green Dot sign-up on the same window, so a roster holds two position
  # titles. Every sort test needs that: with one position and one start time the
  # report's own comparator falls straight through to years then callsign, and
  # an expectation written in that order passes whether or not the sort ran.
  def create_green_dot(callsign, years: [])
    @gd_slot ||= create_slot(@green_dot, begins: @slot.begins, ends: @slot.ends)
    person = create_person(callsign, years: years)
    sign_up(person, @gd_slot)
    person
  end

  def create_ranger(callsign, years: [], gender: nil, motorpool: false, insurance: false, blacklisted: false)
    person = create_person(callsign, years: years)
    person.update!(gender_identity: gender) if gender
    person.update!(vehicle_blacklisted: true) if blacklisted

    if motorpool
      PersonAgreement.create!(person:, agreement_tag: Document::MOTORPOOL_POLICY_TAG, year: YEAR)
    end
    if insurance
      record_authorization(person, PersonAuthorization::ORG_VEHICLE_INSURANCE, year: YEAR)
    end

    sign_up(person, @slot)
    person
  end

  # The callsigns of one roster's desktop table, in the order it renders them.
  def roster_callsigns(selector)
    css_select("#{selector} .hidden.lg\\:block tbody th[scope=row] a").map { |link| link.text.strip }
  end
end
