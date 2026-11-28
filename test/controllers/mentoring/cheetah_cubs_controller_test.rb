# frozen_string_literal: true

require "test_helper"

# Mentoring › Cheetah Cubs: the gate, the year's shift cards, one shift's
# roster, the save and its refusals, and the Graduate button.
class Mentoring::CheetahCubsControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TimesheetAdminTestHelper # ensure_role / grant_role
  include CheetahCubTestHelper
  include DomIdTestHelper
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  YEAR = CheetahCubTestHelper::CUB_YEAR
  DENY_MESSAGE = "Admin or Mentor role required to manage Cheetah Cubs."

  setup do
    # After the shift of Aug 29, in its year.
    travel_to Time.zone.local(YEAR, 9, 2, 12, 0, 0)
    Rails.cache.clear
    Current.reset
    setup_cheetah_cub_season

    @admin = person(:auditor_ranger)
    @mentor = person(:echelon_ranger)
    @outsider = person(:inactive_ranger)
    ensure_role(Role::ADMIN, "Admin")
    ensure_role(Role::MENTOR_INTERFACE, "Mentor")
    ensure_role(Role::VC_INTERFACE, "Volunteer Coordinator")
    grant_role(@admin, Role::ADMIN)
    grant_role(@mentor, Role::MENTOR_INTERFACE)
    grant_role(@outsider, Role::VC_INTERFACE)
    Current.person = @admin
  end

  teardown do
    Current.reset
    Rails.cache.clear
    travel_back
  end

  def fields(mentor: nil, status: PersonMentor::STATUS_PENDING, notes: "")
    { mentor_id: mentor&.id.to_s, status:, notes: }
  end

  # Posts the shift as a page drawn just now would: each row with the `was` of
  # what is stored, unless the row names its own (a page drawn earlier).
  def save_shift(cubs, **extra)
    rows = cubs.to_h { |person, row| [person.id, { was: cub_was(person), **row }] }
    post mentoring_cheetah_cubs_shift_path(@cub_slot), params: { cubs: rows, **extra }
  end

  # --- the gate ---

  test "an admin and a mentor get in, and anyone else is turned away from every action" do
    [@admin, @mentor].each do |reader|
      sign_in_as(reader)
      get mentoring_cheetah_cubs_path(year: YEAR)
      assert_response :success
    end

    sign_in_as(@outsider)
    get mentoring_cheetah_cubs_path(year: YEAR)
    assert_redirected_to me_root_path
    assert_equal DENY_MESSAGE, flash[:error]
    get mentoring_cheetah_cubs_shift_path(@cub_slot)
    assert_redirected_to me_root_path
    save_shift({ @marmot => fields(mentor: @ferrous) })
    assert_redirected_to me_root_path
    assert_nil walk_of(@marmot)
  end

  # --- the index ---

  test "the index lists the year's shifts with both sign-up lists and what is left to do" do
    cub_walk(@marmot, @ferrous, PersonMentor::STATUS_PASS)
    cub_shift(29, year: YEAR - 1)
    sign_in_as(@mentor)

    get mentoring_cheetah_cubs_path(year: YEAR)

    assert_response :success
    assert_select "a[href=?]", mentoring_cheetah_cubs_shift_path(@cub_slot), text: /Manage/, count: 1
    assert_select "main a", text: /Manage/, count: 1
    assert_select "p", text: "Cheetah Cubs: Hubcap and Marmot."
    assert_select "p", text: "Cheetahs: Cinder and Ferrous."
    assert_select ".badge", text: /1 needs a Cheetah/
    assert_select ".badge", text: /1 ready to graduate/
    assert_match "1 of 2", response.body
    assert_unique_dom_ids
  end

  test "a shift no one signed up for has a card with no meter" do
    PersonSlot.where(slot_id: @cub_slot.id).delete_all
    sign_in_as(@mentor)

    get mentoring_cheetah_cubs_path(year: YEAR)

    assert_select "p", text: "Cheetah Cubs: none signed up."
    assert_no_match "Cheetahs Assigned", response.body
    assert_select "progress, [role=progressbar]", count: 0
  end

  test "a year with no Cheetah Cub shifts says so" do
    sign_in_as(@mentor)

    get mentoring_cheetah_cubs_path(year: YEAR - 2)

    assert_response :success
    assert_match "No Cheetah Cub shifts are scheduled for #{YEAR - 2}.", response.body
  end

  # --- one shift ---

  test "a shift shows its Cheetahs and a card per Cub, with the Cheetahs signed up offered first" do
    other = cheetah("Bramble")
    cub_walk(@marmot, @ferrous, PersonMentor::STATUS_BONK, notes: "Left early.")
    sign_in_as(@mentor)

    get mentoring_cheetah_cubs_shift_path(@cub_slot)

    assert_response :success
    assert_select "th", text: "Ferrous"
    assert_select "td", text: "Marmot"
    assert_select "div#cub-#{@marmot.id} h3", text: "Marmot"
    assert_select "select#cub-#{@marmot.id}-status option[selected][value=bonk]"
    assert_select "select#cub-#{@marmot.id}-mentor optgroup[label='Cheetahs on This Shift'] option[selected][value='#{@ferrous.id}']"
    assert_select "select#cub-#{@marmot.id}-mentor optgroup[label='Other Cheetahs'] option[value='#{other.id}']"
    assert_select "textarea#cub-#{@marmot.id}-notes", text: "Left early."
    assert_select "select#cub-#{@hubcap.id}-mentor option[selected]", text: MentorHelper::NO_MENTOR
    assert_select "input[type=hidden]#cub-#{@marmot.id}-was[name=?][value=?]", "cubs[#{@marmot.id}][was]", cub_was(@marmot)
    assert_select "button[name=graduate]", count: 0
    assert_unique_dom_ids
  end

  test "a Cheetah who is paired but no longer signed up or holding the position is still listed and offered" do
    cub_walk(@marmot, @ferrous, PersonMentor::STATUS_PENDING)
    PersonPosition.where(person_id: @ferrous.id).delete_all
    PersonSlot.where(person_id: @ferrous.id).delete_all
    sign_in_as(@mentor)

    get mentoring_cheetah_cubs_shift_path(@cub_slot)

    assert_response :success
    # Cinder signed up, Ferrous paired only: two rows, and the badge counts both.
    assert_select "section", text: /Cheetahs on This Shift\s*2/
    assert_select "tr", text: /Ferrous\s+Not signed up\s+Marmot/
    assert_select "select#cub-#{@marmot.id}-mentor optgroup[label='No Longer a Cheetah'] option[selected][value='#{@ferrous.id}']"
    assert_select "select#cub-#{@hubcap.id}-mentor optgroup[label='No Longer a Cheetah']", count: 0
  end

  test "each Cheetah's row names the Cheetah shift they signed up for, once" do
    # A second Cheetah shift at the same time, as 2023 had, and one later.
    same_time = cheetah_shift(29)
    later = cheetah_shift(29, from: 12, to: 16)
    sign_up(@cinder, same_time)
    juniper = cheetah("Juniper", signed_up_for: later)
    sign_in_as(@mentor)

    get mentoring_cheetah_cubs_shift_path(@cub_slot)

    rows = css_select("main table tbody tr").to_h { |row| [row.at("th").text.strip, row.css("td").first.text.squish] }
    assert_equal %w[Cinder Ferrous Juniper], rows.keys
    assert_equal "Sat Aug 29 @ 08:30 to 14:30", rows["Ferrous"]
    assert_equal "Sat Aug 29 @ 08:30 to 14:30", rows["Cinder"]
    assert_equal "Sat Aug 29 @ 12:30 to 16:30", rows[juniper.callsign]
  end

  test "a slot of another position is not a Cheetah Cub shift" do
    sign_in_as(@mentor)

    get mentoring_cheetah_cubs_shift_path(@cheetah_slot)

    assert_redirected_to mentoring_cheetah_cubs_path(year: YEAR)
    assert_match "not a Cheetah Cub shift", flash[:error]
  end

  # --- saving ---

  test "a save records the shift and comes back to it" do
    sign_in_as(@mentor)

    save_shift({ @marmot => fields(mentor: @ferrous, status: PersonMentor::STATUS_PASS, notes: "Sharp.\r\nReady."),
                 @hubcap => fields })

    assert_redirected_to mentoring_cheetah_cubs_shift_path(@cub_slot)
    assert_equal "Recorded 1 Cheetah Cub.", flash[:success]
    walk = walk_of(@marmot)
    assert_equal [@ferrous.id, PersonMentor::STATUS_PASS, "Sharp.\nReady."], [walk.mentor_id, walk.status, walk.notes]
    assert_nil walk_of(@hubcap)
    assert_equal Person::RETIRED, @marmot.reload.status

    save_shift({ @marmot => fields })
    assert_equal "Cleared 1.", flash[:success]
    assert_nil walk_of(@marmot)
  end

  test "a refused row comes back at 422 as typed, and nothing is written" do
    sign_in_as(@mentor)

    save_shift({ @marmot => fields(mentor: @ferrous, notes: "Kept."), @hubcap => fields(status: PersonMentor::STATUS_PASS) })

    assert_response :unprocessable_entity
    assert_select "[role=alert]", text: /Nothing Was Recorded\s*1 row below still needs fixing:\s*Hubcap\./
    assert_select "div#cub-#{@hubcap.id}-error", text: /Pick a Cheetah before recording a result or notes/
    assert_select "select#cub-#{@hubcap.id}-status option[selected][value=pass]"
    assert_select "textarea#cub-#{@marmot.id}-notes", text: "Kept."
    assert_select "form[data-unsaved-changes-dirty-value=true]"
    assert_nil walk_of(@marmot)
  end

  test "a row in another shape is refused and shows what is stored" do
    cub_walk(@marmot, @ferrous, PersonMentor::STATUS_PASS)
    sign_in_as(@mentor)

    post mentoring_cheetah_cubs_shift_path(@cub_slot),
         params: { cubs: { @marmot.id => { status: "pending" }, @hubcap.id => fields.merge(was: cub_was(@hubcap), notes: ["a"]) } }

    assert_response :unprocessable_entity
    assert_select "div#cub-#{@marmot.id}-error", text: /This row could not be read/
    assert_select "div#cub-#{@hubcap.id}-error", text: /This row could not be read/
    assert_select "select#cub-#{@marmot.id}-status option[selected][value=pass]"
    assert_equal PersonMentor::STATUS_PASS, walk_of(@marmot).status
  end

  # --- a page drawn earlier ---

  test "a save from a page drawn earlier leaves the rows it did not change as someone else saved them" do
    drawn = cub_was(@hubcap)
    cub_walk(@hubcap, @cinder, PersonMentor::STATUS_PENDING)
    sign_in_as(@mentor)

    save_shift({ @marmot => fields(mentor: @ferrous), @hubcap => fields.merge(was: drawn) })

    assert_equal "Recorded 1 Cheetah Cub.", flash[:success]
    assert_equal @cinder.id, walk_of(@hubcap).mentor_id
  end

  test "a row someone else saved meanwhile is refused and shows their save, beside what was typed elsewhere" do
    drawn = cub_was(@hubcap)
    cub_walk(@hubcap, @cinder, PersonMentor::STATUS_BONK, notes: "Theirs.")
    sign_in_as(@mentor)

    save_shift({ @marmot => fields(mentor: @ferrous, notes: "Mine."),
                 @hubcap => fields(mentor: @ferrous, status: PersonMentor::STATUS_PASS).merge(was: drawn) })

    assert_response :unprocessable_entity
    assert_select "div#cub-#{@hubcap.id}-error", text: /Someone else saved this Cheetah Cub after you opened the page/
    assert_select "select#cub-#{@hubcap.id}-status option[selected][value=bonk]"
    assert_select "select#cub-#{@hubcap.id}-mentor option[selected][value='#{@cinder.id}']"
    assert_select "textarea#cub-#{@hubcap.id}-notes", text: "Theirs."
    assert_select "input#cub-#{@hubcap.id}-was[value=?]", cub_was(@hubcap)
    # Marmot's row is still as typed, with the `was` it was sent.
    assert_select "textarea#cub-#{@marmot.id}-notes", text: "Mine."
    assert_select "input#cub-#{@marmot.id}-was[value=?]", cub_was(@marmot)
    assert_nil walk_of(@marmot)
  end

  test "Graduate from a page drawn before someone else bonked the Cub restores no one" do
    cub_walk(@marmot, @ferrous, PersonMentor::STATUS_PASS)
    drawn = cub_was(@marmot)
    walk_of(@marmot).update!(status: PersonMentor::STATUS_BONK)
    sign_in_as(@mentor)

    assert_no_enqueued_jobs only: CheetahCubGraduationJob do
      save_shift({ @marmot => fields(mentor: @ferrous, status: PersonMentor::STATUS_PASS).merge(was: drawn) },
                 graduate: @marmot.id)
    end

    assert_match(/\AMarmot was not graduated\. Graduating needs a saved result of Passed/, flash[:error])
    assert_equal PersonMentor::STATUS_BONK, walk_of(@marmot).status
    assert_equal Person::RETIRED, @marmot.reload.status
  end

  # --- graduating ---

  test "Graduate is offered for a saved pass of a retired Cub, and nowhere else" do
    quartz = cub("Quartz", @cub_slot, status: Person::INACTIVE_EXTENSION)
    cub_walk(@marmot, @ferrous, PersonMentor::STATUS_PASS)
    cub_walk(@hubcap, @cinder, PersonMentor::STATUS_PENDING)
    cub_walk(quartz, @cinder, PersonMentor::STATUS_PASS)
    sign_in_as(@mentor)

    get mentoring_cheetah_cubs_shift_path(@cub_slot)

    assert_select "button[name=graduate]", count: 1
    assert_select "div#cub-#{@marmot.id}-graduate button[name=graduate][value='#{@marmot.id}']", text: /Graduate Marmot/
    # A saved pass that cannot be graduated says why; no pass says nothing.
    assert_select "div#cub-#{quartz.id}-graduate",
                  text: /Passed\. Graduate restores a retired Ranger, and Quartz is inactive extension\./
    assert_select "div#cub-#{@hubcap.id}-graduate", count: 0
  end

  test "a pass on a shift still to come, or beside a status that was active all along, says why there is no Graduate" do
    upcoming = cub_shift(5).tap { |slot| slot.update!(begins: Time.zone.local(YEAR, 9, 5, 10, 0, 0), ends: Time.zone.local(YEAR, 9, 5, 14, 0, 0)) }
    early = cub("Early", upcoming)
    dusty = cub("Dusty", upcoming, status: Person::ACTIVE)
    [early, dusty].each { |person| cub_walk(person, @ferrous, PersonMentor::STATUS_PASS) }
    sign_in_as(@mentor)

    get mentoring_cheetah_cubs_shift_path(upcoming)

    assert_select "button[name=graduate]", count: 0
    assert_select "div#cub-#{early.id}-graduate", text: "Passed. Graduate is offered once this shift has started."
    assert_select "div#cub-#{dusty.id}-graduate", text: "Passed. Dusty is already active, so there is no one to graduate."
    assert_no_match "Graduated.", response.body
  end

  test "Graduate saves the shift as typed, restores the Cub and queues the congratulations" do
    cub_walk(@marmot, @ferrous, PersonMentor::STATUS_PASS)
    sign_in_as(@mentor)

    assert_enqueued_with(job: CheetahCubGraduationJob, args: [@marmot.id, @mentor.id]) do
      save_shift({ @marmot => fields(mentor: @ferrous, status: PersonMentor::STATUS_PASS, notes: "Ready."),
                   @hubcap => fields(mentor: @cinder) }, graduate: @marmot.id)
    end

    assert_redirected_to mentoring_cheetah_cubs_shift_path(@cub_slot)
    assert_equal "Marmot graduated to active. A congratulations email goes out in 10 minutes.", flash[:success]
    assert_equal Person::ACTIVE, @marmot.reload.status
    assert_equal "Ready.", walk_of(@marmot).notes
    assert_equal @cinder.id, walk_of(@hubcap).mentor_id

    follow_redirect!
    assert_select "div#cub-#{@marmot.id}-graduate", text: /Graduated\. Marmot is an active Ranger again\./
    assert_select "button[name=graduate]", count: 0
  end

  test "Graduate does nothing when the typed result is no longer a pass, or the save is refused" do
    cub_walk(@marmot, @ferrous, PersonMentor::STATUS_PASS)
    sign_in_as(@mentor)

    assert_no_enqueued_jobs only: CheetahCubGraduationJob do
      save_shift({ @marmot => fields(mentor: @ferrous, status: PersonMentor::STATUS_BONK) }, graduate: @marmot.id)
      # The refusal names the Cub and says the shift's changes were saved.
      assert_match(/\AMarmot was not graduated\..+has started\. Recorded 1 Cheetah Cub\.\z/, flash[:error])

      save_shift({ @marmot => fields(status: PersonMentor::STATUS_PASS) }, graduate: @marmot.id)
      assert_response :unprocessable_entity
    end

    assert_equal Person::RETIRED, @marmot.reload.status
  end

  test "a second submit of a Graduate that went through says so instead of refusing" do
    cub_walk(@marmot, @ferrous, PersonMentor::STATUS_PASS)
    drawn = cub_was(@marmot)
    sign_in_as(@mentor)
    row = { @marmot => fields(mentor: @ferrous, status: PersonMentor::STATUS_PASS).merge(was: drawn) }

    assert_enqueued_jobs 1, only: CheetahCubGraduationJob do
      save_shift(row, graduate: @marmot.id)
    end
    # The second one queues no second email.
    assert_no_enqueued_jobs only: CheetahCubGraduationJob do
      save_shift(row, graduate: @marmot.id)
    end

    assert_equal "Marmot has already graduated to active.", flash[:success]
  end

  test "a past year's shift can be corrected but offers no Graduate" do
    last_year = cub_shift(29, year: YEAR - 1)
    old = cub("Old", last_year)
    cub_walk(old, @ferrous, PersonMentor::STATUS_PASS, year: YEAR - 1)
    sign_in_as(@mentor)

    get mentoring_cheetah_cubs_shift_path(last_year)

    assert_response :success
    assert_match "This shift is from #{YEAR - 1}.", response.body
    assert_select "button[name=graduate]", count: 0
    assert_select "div#cub-#{old.id}-graduate", text: "Passed. Graduating happens in the year of the shift."

    post mentoring_cheetah_cubs_shift_path(last_year),
         params: { cubs: { old.id => fields(mentor: @ferrous, status: PersonMentor::STATUS_PASS, notes: "Corrected.")
                                       .merge(was: cub_was(old, year: YEAR - 1)) } }
    assert_equal "Corrected.", walk_of(old, year: YEAR - 1).notes
  end
end
