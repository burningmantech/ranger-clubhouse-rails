# frozen_string_literal: true

require "test_helper"

# Mentoring › Cheetah Cubs' owner: which Cheetah shifts stand beside a Cub
# shift, what a save of one shift accepts and writes, and the graduation that
# restores a Cub who passed.
class CheetahCubsTest < ActiveSupport::TestCase
  include CheetahCubTestHelper
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  YEAR = CheetahCubTestHelper::CUB_YEAR

  setup do
    # After the shifts of Aug 29 to 31, in their year.
    travel_to Time.zone.local(YEAR, 9, 2, 12, 0, 0)
    Rails.cache.clear
    Current.reset
    setup_cheetah_cub_season
    Current.person = person(:auditor_ranger)
  end

  teardown do
    Current.person = nil
    Current.reset
    Rails.cache.clear
    travel_back
  end

  def shift(slot = @cub_slot) = CheetahCubs.for_slot(slot)

  # --- the shifts ---

  test "a Cub shift takes the Cheetah shifts whose time overlaps it" do
    none_slot = cub_shift(30)
    two_slot = cub_shift(31)
    early = cheetah_shift(31)
    late = cheetah_shift(31, from: 12, to: 16)
    # Ends as the Cub shift begins: beside it, not over it.
    cheetah_shift(31, from: 6, to: 9).update!(ends: Time.zone.local(YEAR, 8, 31, 10, 0, 0))
    juniper = cheetah("Juniper", signed_up_for: late)
    sign_up(@ferrous, early)

    shifts = CheetahCubs.shifts_for_year(YEAR)

    assert_equal [@cub_slot.id, none_slot.id, two_slot.id], shifts.map { |entry| entry.slot.id }
    assert_equal %w[Cinder Ferrous], shifts[0].cheetahs.map(&:callsign)
    assert_equal %w[Hubcap Marmot], shifts[0].cubs.map { |entry| entry.person.callsign }
    assert_empty shifts[1].cheetah_slots
    assert_empty shifts[1].cheetahs
    assert_equal [early.id, late.id], shifts[2].cheetah_slots.map(&:id)
    assert_equal [@ferrous.id, juniper.id], shifts[2].cheetahs.map(&:id)
  end

  test "Cheetah shifts that begin together are listed oldest first" do
    # Sorted by begins alone, MariaDB settles a tie by the id's bytes, low byte
    # first: 256 came before 255. These two ids sit either side of such an edge.
    edge = ((@cheetah_slot.id / 256) + 2) * 256
    older = cheetah_shift(30, id: edge - 1)
    newer = cheetah_shift(30, id: edge)

    assert_equal [older.id, newer.id], shift(cub_shift(30)).cheetah_slots.map(&:id)
  end

  test "a year with no Cub shifts lists none, and another year's are left out" do
    cub_shift(29, year: YEAR - 1)

    assert_empty CheetahCubs.shifts_for_year(YEAR - 2)
    assert_equal 1, CheetahCubs.shifts_for_year(YEAR - 1).size
    assert_equal 1, CheetahCubs.shifts_for_year(YEAR).size
  end

  test "the pool is everyone holding the Cheetah position, by callsign" do
    cheetah("anvil")

    assert_equal %w[anvil Cinder Ferrous], CheetahCubs.mentor_pool.map(&:callsign)
  end

  # --- saving a shift ---

  test "a pairing is one row under the Cheetah Cub position, and a later save updates it in place" do
    result = CheetahCubs.record!(shift, { @marmot.id => cub_row(@marmot, mentor: @ferrous) })

    assert_predicate result, :ok?
    assert_equal [1, 0], [result.saved_count, result.cleared_count]
    walk = walk_of(@marmot)
    assert_equal [@ferrous.id, PersonMentor::STATUS_PENDING, nil, nil], [walk.mentor_id, walk.status, walk.notes, walk.timesheet_id]

    # Another Cheetah, a result and notes: the same row, so the notes stay with the Cub.
    CheetahCubs.record!(shift, { @marmot.id => cub_row(@marmot, mentor: @ferrous, status: PersonMentor::STATUS_PASS, notes: "Sharp.") })
    result = CheetahCubs.record!(shift, { @marmot.id => cub_row(@marmot, mentor: @cinder, status: PersonMentor::STATUS_PASS, notes: "Sharp.") })

    assert_equal 1, result.saved_count
    assert_equal 1, PersonMentor.where(person_id: @marmot.id, position_id: Position::CHEETAH_CUB).count
    assert_equal [walk.id, @cinder.id, "Sharp."], walk_of(@marmot).then { |row| [row.id, row.mentor_id, row.notes] }
  end

  test "an unchanged row writes nothing" do
    cub_walk(@marmot, @ferrous, PersonMentor::STATUS_BONK, notes: "Left early.")

    result = assert_no_difference -> { ActionLog.count } do
      CheetahCubs.record!(shift, { @marmot.id => cub_row(@marmot, mentor: @ferrous, status: PersonMentor::STATUS_BONK, notes: "Left early.") })
    end

    assert_equal [0, 0], [result.saved_count, result.cleared_count]
  end

  test "one Cheetah may be paired with two Cubs of a shift" do
    result = CheetahCubs.record!(shift, { @marmot.id => cub_row(@marmot, mentor: @ferrous),
                                          @hubcap.id => cub_row(@hubcap, mentor: @ferrous) })

    assert_predicate result, :ok?
    assert_equal %w[Hubcap Marmot], shift.cubs_of(@ferrous).map { |entry| entry.person.callsign }
  end

  test "No mentor with Pending and no notes clears the row, and leaves other positions' walks alone" do
    setup_alpha_position
    cub_walk(@marmot, @ferrous, PersonMentor::STATUS_PASS)
    alpha = PersonMentor.create!(person_id: @marmot.id, mentor_id: @cinder.id, mentor_year: YEAR,
                                 position_id: Position::ALPHA, status: PersonMentor::STATUS_PASS)

    result = CheetahCubs.record!(shift, { @marmot.id => cub_row(@marmot) })

    assert_equal [0, 1], [result.saved_count, result.cleared_count]
    assert_nil walk_of(@marmot)
    assert PersonMentor.exists?(alpha.id)
  end

  test "a row for someone not signed up for the shift is dropped" do
    stranger = create_person("Stranger", status: Person::RETIRED)

    result = CheetahCubs.record!(shift, { stranger.id => cub_row(stranger, mentor: @ferrous, status: PersonMentor::STATUS_PASS) })

    assert_predicate result, :ok?
    assert_nil walk_of(stranger)
  end

  test "a refused row means no part of the shift is written" do
    outsider = create_person("Outsider")
    cases = {
      cub_row(@hubcap, status: PersonMentor::STATUS_PASS) => /Pick a Cheetah before recording a result or notes/,
      cub_row(@hubcap, notes: "Late.") => /Pick a Cheetah before recording a result or notes/,
      cub_row(@hubcap, mentor: @ferrous, status: "abstain") => /Pick a result from the list/,
      cub_row(@hubcap, mentor: @hubcap) => /cannot be their own Cheetah/,
      cub_row(@hubcap, mentor: outsider) => /does not hold the Mentor - Cheetah position/,
      cub_row(@hubcap, mentor: @ferrous, notes: "x" * (CheetahCubs::NOTES_MAX + 1)) => /at most 2,000 characters/,
      CheetahCubs::Row.new(person_id: @hubcap.id, malformed: true) => /could not be read/
    }

    cases.each do |row, message|
      result = CheetahCubs.record!(shift, { @marmot.id => cub_row(@marmot, mentor: @ferrous), @hubcap.id => row })

      assert_match message, result.row_errors[@hubcap.id]
      assert_equal [@hubcap.id], result.row_errors.keys
      assert_equal 0, PersonMentor.where(position_id: Position::CHEETAH_CUB).count
    end
  end

  # --- a page drawn earlier ---

  test "a row left as drawn does not undo someone else's later save" do
    drawn = { @marmot.id => cub_row(@marmot), @hubcap.id => cub_row(@hubcap) }
    cub_walk(@hubcap, @cinder, PersonMentor::STATUS_PASS, notes: "Theirs.")

    # Only Marmot was changed on the earlier page; Hubcap's row is as drawn.
    result = CheetahCubs.record!(shift, drawn.merge(@marmot.id => cub_row(@marmot, mentor: @ferrous, was: drawn[@marmot.id].was)))

    assert_predicate result, :ok?
    assert_equal [1, 0], [result.saved_count, result.cleared_count]
    assert_equal [@cinder.id, PersonMentor::STATUS_PASS, "Theirs."],
                 walk_of(@hubcap).then { |row| [row.mentor_id, row.status, row.notes] }
  end

  test "a row changed here and by someone else since is refused, and nothing is written" do
    was = cub_was(@hubcap)
    cub_walk(@hubcap, @cinder, PersonMentor::STATUS_BONK)

    result = CheetahCubs.record!(shift, { @marmot.id => cub_row(@marmot, mentor: @ferrous),
                                          @hubcap.id => cub_row(@hubcap, mentor: @ferrous, status: PersonMentor::STATUS_PASS, was:) })

    assert_match(/Someone else saved this Cheetah Cub after you opened the page/, result.row_errors[@hubcap.id])
    assert_equal [@hubcap.id], result.conflicts
    assert_equal PersonMentor::STATUS_BONK, walk_of(@hubcap).status
    assert_nil walk_of(@marmot)
  end

  test "a row someone else cleared since is refused rather than reported as recorded" do
    cub_walk(@marmot, @ferrous, PersonMentor::STATUS_PENDING)
    was = cub_was(@marmot)
    walk_of(@marmot).destroy!

    result = CheetahCubs.record!(shift, { @marmot.id => cub_row(@marmot, mentor: @ferrous, status: PersonMentor::STATUS_PASS, was:) })

    assert_equal [@marmot.id], result.conflicts
    assert_nil walk_of(@marmot)
  end

  test "the same change made twice is already stored, not a conflict" do
    was = cub_was(@marmot)
    cub_walk(@marmot, @ferrous, PersonMentor::STATUS_PASS)

    result = CheetahCubs.record!(shift, { @marmot.id => cub_row(@marmot, mentor: @ferrous, status: PersonMentor::STATUS_PASS, was:) })

    assert_predicate result, :ok?
    assert_not_predicate result, :changed?
  end

  # RedactDatabase empties the notes to "", where a save stores nil.
  test "notes stored as an empty string are not a change" do
    cub_walk(@marmot, @ferrous, PersonMentor::STATUS_PENDING, notes: "")

    result = assert_no_difference -> { ActionLog.count } do
      CheetahCubs.record!(shift, { @marmot.id => cub_row(@marmot, mentor: @ferrous) })
    end

    assert_not_predicate result, :changed?
    assert_equal "", walk_of(@marmot).notes
  end

  test "a stored Cheetah who lost the position can still be saved" do
    cub_walk(@marmot, @ferrous, PersonMentor::STATUS_PENDING)
    PersonPosition.where(person_id: @ferrous.id).delete_all
    PersonSlot.where(person_id: @ferrous.id).delete_all

    result = CheetahCubs.record!(shift, { @marmot.id => cub_row(@marmot, mentor: @ferrous, status: PersonMentor::STATUS_PASS) })

    assert_predicate result, :ok?
    assert_equal PersonMentor::STATUS_PASS, walk_of(@marmot).status
  end

  # --- graduating ---

  test "graduating restores active status, revokes the Cub position and queues the congratulations" do
    cub_walk(@marmot, @ferrous, PersonMentor::STATUS_PASS)
    later = cub_shift(5).tap { |slot| slot.update!(begins: Time.zone.local(YEAR, 9, 5, 10, 0, 0), ends: Time.zone.local(YEAR, 9, 5, 14, 0, 0)) }
    sign_up(@marmot, later)
    by = Current.person

    graduate = nil
    assert_enqueued_with(job: CheetahCubGraduationJob, args: [@marmot.id, by.id], at: CheetahCubs::CONGRATULATE_AFTER.from_now) do
      graduate = CheetahCubs.graduate!(shift, @marmot.id, by:)
    end

    assert_equal @marmot, graduate
    assert_equal Person::ACTIVE, @marmot.reload.status
    status = PersonStatus.where(person_id: @marmot.id).order(:id).last
    assert_equal [Person::RETIRED, Person::ACTIVE, "Cheetah Cub graduation"], [status.old_status, status.new_status, status.reason]
    assert_not PersonPosition.exists?(person_id: @marmot.id, position_id: Position::CHEETAH_CUB)
    # The shift just walked stays on the schedule; one still to come goes with the position.
    assert PersonSlot.exists?(person_id: @marmot.id, slot_id: @cub_slot.id)
    assert_not PersonSlot.exists?(person_id: @marmot.id, slot_id: later.id)
    assert_predicate shift.cubs.find { |entry| entry.person.id == @marmot.id }, :graduated?
  end

  test "graduating is refused, and nothing is queued, unless every condition holds" do
    extension = cub("Quartz", @cub_slot, status: Person::INACTIVE_EXTENSION)
    not_signed_up = create_person("Gravel", status: Person::RETIRED)
    cub_walk(extension, @ferrous, PersonMentor::STATUS_PASS)
    cub_walk(not_signed_up, @ferrous, PersonMentor::STATUS_PASS)
    cub_walk(@hubcap, @ferrous, PersonMentor::STATUS_BONK)

    assert_no_enqueued_jobs do
      [extension, not_signed_up, @hubcap, @marmot].each do |person|
        assert_nil CheetahCubs.graduate!(shift, person.id, by: Current.person)
        assert_not_equal Person::ACTIVE, person.reload.status
      end
    end
  end

  test "a pass beside an active status is not a graduation, and each refusal has its reason" do
    active = cub("Dusty", @cub_slot, status: Person::ACTIVE)
    extension = cub("Quartz", @cub_slot, status: Person::INACTIVE_EXTENSION)
    [active, extension, @marmot].each { |person| cub_walk(person, @ferrous, PersonMentor::STATUS_PASS) }
    roster = shift
    by_callsign = roster.cubs.index_by { |entry| entry.person.callsign }

    assert_not_predicate by_callsign["Dusty"], :graduated?
    assert_empty roster.graduated
    assert_equal :status, roster.graduate_blocker(by_callsign["Dusty"])
    assert_equal :status, roster.graduate_blocker(by_callsign["Quartz"])
    assert_equal :no_pass, roster.graduate_blocker(by_callsign["Hubcap"])
    assert_nil roster.graduate_blocker(by_callsign["Marmot"])
    assert_equal ["Marmot"], roster.ready.map { |entry| entry.person.callsign }

    CheetahCubs.graduate!(roster, @marmot.id, by: Current.person)
    graduated = shift.cubs.find { |entry| entry.person.id == @marmot.id }
    assert_predicate graduated, :graduated?
    assert_equal :graduated, shift.graduate_blocker(graduated)

    # Set back by hand: no longer active, so no longer shown as graduated.
    @marmot.reload.update_columns(status: Person::RETIRED)
    assert_not_predicate shift.cubs.find { |entry| entry.person.id == @marmot.id }, :graduated?
  end

  test "a Cheetah is listed with the Cheetah shifts they signed up for, not every one beside the Cub shift" do
    second = cheetah_shift(29)
    juniper = cheetah("Juniper", signed_up_for: second)

    roster = shift

    assert_equal [@cheetah_slot.id, second.id], roster.cheetah_slots.map(&:id)
    assert_equal [@cheetah_slot.id], roster.slots_of(@ferrous).map(&:id)
    assert_equal [second.id], roster.slots_of(juniper).map(&:id)
    assert_empty roster.slots_of(cheetah("Bramble"))
  end

  test "graduating waits for the shift to start and stays in the shift's own year" do
    upcoming = cub_shift(5).tap { |slot| slot.update!(begins: Time.zone.local(YEAR, 9, 5, 10, 0, 0), ends: Time.zone.local(YEAR, 9, 5, 14, 0, 0)) }
    early = cub("Early", upcoming)
    cub_walk(early, @ferrous, PersonMentor::STATUS_PASS)
    last_year = cub_shift(29, year: YEAR - 1)
    old = cub("Old", last_year)
    cub_walk(old, @ferrous, PersonMentor::STATUS_PASS, year: YEAR - 1)

    assert_no_enqueued_jobs do
      assert_nil CheetahCubs.graduate!(shift(upcoming), early.id, by: Current.person)
      assert_nil CheetahCubs.graduate!(shift(last_year), old.id, by: Current.person)
    end
    assert_equal :not_started, shift(upcoming).graduate_blocker(shift(upcoming).cubs.first)
    assert_equal :other_year, shift(last_year).graduate_blocker(shift(last_year).cubs.first)
    assert_equal [Person::RETIRED, Person::RETIRED], [early.reload.status, old.reload.status]
  end
end
