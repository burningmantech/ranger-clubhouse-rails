# frozen_string_literal: true

# Mentoring › Cheetah Cubs: a retired Ranger (the Cheetah Cub) walks one
# Cheetah Cub shift beside a mentor (the Cheetah) to come back to active
# status. This is the year's Cub shifts with both sign-up lists, the pairing,
# the result and the notes, and the graduation that restores the status.
#
# A walk is one person_mentor row per Cub per year, under
# Position::CHEETAH_CUB with no timesheet_id: the Alpha shape, so it holds an
# Alpha result and always names its Cheetah. Pending with no Cheetah and no
# notes is no row. Every Alpha reader filters on the Alpha position and every
# ART reader takes rows by timesheet_id, so these rows show on no other page.
module CheetahCubs
  # Who Graduate restores (owner, 2026-11-28: retired only).
  GRADUATE_FROM = [Person::RETIRED].freeze
  NOTES_MAX = 2_000
  # How long the congratulations wait, so a graduation made by mistake can be
  # undone first (CheetahCubGraduationJob reads the status again).
  CONGRATULATE_AFTER = 10.minutes
  GRADUATION_REASON = "Cheetah Cub graduation"

  # One Cheetah Cub: `walk` is the year's person_mentor row, or nil.
  # `graduated` says this page restored them in the shift's year and they are
  # active still: a pass beside an active status alone does not, since anyone
  # signed up is listed and a status can be changed by hand.
  Cub = Data.define(:person, :walk, :graduated) do
    def mentor = walk&.mentor
    def mentor_id = walk&.mentor_id
    def status = walk&.status || PersonMentor::STATUS_PENDING
    def notes = walk&.notes
    def paired? = mentor_id.present?
    def passed? = status == PersonMentor::STATUS_PASS
    def graduated? = graduated
    # What the page draws into the row, for a save to compare (Row#was).
    def fingerprint = CheetahCubs.fingerprint(mentor_id, status, notes)
  end

  # A Cheetah Cub shift, with the Cheetah shifts whose time overlaps it and
  # everyone signed up for those. `cheetah_sign_ups` is which of those shifts
  # each Cheetah signed up for, by person id.
  Shift = Data.define(:slot, :cubs, :cheetah_slots, :cheetahs, :cheetah_sign_ups) do
    def year = slot.begins_year

    # Only once the shift has started: graduating revokes the Cub position,
    # which drops sign-ups still to come and would take the Cub off this
    # roster. Only in the shift's own year: an old pass must not offer the
    # button to someone who retired again since.
    def graduating? = slot.has_started && year == Current.year

    # Why a Cub cannot be graduated here and now, or nil when they can.
    def graduate_blocker(cub)
      return :no_pass unless cub.passed?
      return :graduated if cub.graduated?
      return :status unless GRADUATE_FROM.include?(cub.person.status)
      return :other_year unless year == Current.year

      :not_started unless slot.has_started
    end

    def graduable?(cub) = graduate_blocker(cub).nil?

    def need_cheetah = cubs.reject(&:paired?)
    def ready = cubs.select { |cub| graduable?(cub) }
    def graduated = cubs.select(&:graduated?)

    # The Cubs a Cheetah is paired with on this shift.
    def cubs_of(cheetah) = cubs.select { |cub| cub.mentor_id == cheetah.id }

    # The Cheetah shifts beside this one that a Cheetah signed up for.
    def slots_of(cheetah) = cheetah_sign_ups[cheetah.id] || []
  end

  # One submitted row. `was` is the fingerprint of the row as the page drew it
  # (Cub#fingerprint). `malformed` marks a row that did not arrive in the
  # form's own shape: it is refused, never read as a request to clear.
  Row = Data.define(:person_id, :mentor_id, :status, :notes, :was, :malformed) do
    def initialize(person_id:, mentor_id: nil, status: "", notes: "", was: nil, malformed: false) = super
    def clear? = mentor_id.nil? && status == PersonMentor::STATUS_PENDING && notes.blank?
    def fingerprint = CheetahCubs.fingerprint(mentor_id, status, notes)
    # Whether the reader changed the row from what the page drew.
    def edited? = !malformed && fingerprint != was
  end

  # `row_errors` is keyed by the Cub's person id; anything in it means
  # nothing was written. `conflicts` are the ids among them that someone else
  # saved since the page was drawn.
  Result = Data.define(:row_errors, :saved_count, :cleared_count, :conflicts) do
    def ok? = row_errors.empty?
    def changed? = (saved_count + cleared_count).positive?
  end

  module_function

  # A form sends a line break as CR LF when Turbo is not driving it.
  def clean(text) = text.to_s.gsub("\r\n", "\n").strip

  # A walk's Cheetah, result and notes as one digest: what the page draws into
  # each row, and what a save compares with the row as stored by then. No walk
  # and a blank one read alike, and so do notes stored as nil or as "".
  def fingerprint(mentor_id, status, notes)
    Digest::SHA256.hexdigest([mentor_id.to_i, status.presence || PersonMentor::STATUS_PENDING, clean(notes)].to_json)
  end

  # The year's Cheetah Cub shifts, earliest first, inactive ones included.
  # @return [Array<Shift>]
  def shifts_for_year(year)
    build(Slot.for_year(year).for_position(Position::CHEETAH_CUB).ordered_by_begins.to_a, year)
  end

  # One shift, in its own year whatever year the reader last looked at.
  # @return [Shift]
  def for_slot(slot) = build([slot], slot.begins_year).first

  # Everyone holding the Cheetah position, by callsign.
  def mentor_pool
    Person.joins(:person_position).where(person_position: { position_id: Position::CHEETAH })
          .select(:id, :callsign).to_a.uniq(&:id).sort_by { |person| person.callsign.to_s.downcase }
  end

  # Record one shift, in one transaction or not at all. Rows for anyone not
  # signed up for the shift drop out, which keeps a hand-edited form to the
  # page's own roster.
  #
  # The form sends every Cub of the shift as the page drew them, so a row is
  # written only when the reader changed it (Row#edited?): one left as drawn
  # stands for what is stored now, and someone else's later save survives. A
  # row changed here and by someone else since is refused. The Cubs' person
  # rows are locked and their walks read again inside the transaction, so two
  # saves of one Cub, or a save and their graduation, take turns.
  #
  # @param shift [Shift]
  # @param rows [Hash{Integer => Row}]
  # @return [Result]
  def record!(shift, rows)
    ids = shift.cubs.map { |cub| cub.person.id }.select { |id| rows.key?(id) }
    allowed = mentor_pool.map(&:id).to_set.merge(shift.cheetahs.map(&:id))
    row_errors = {}
    conflicts = []
    saved = cleared = 0

    PersonMentor.transaction do
      Person.where(id: ids).order(:id).lock.pluck(:id)
      stored = walk_rows(ids, shift.year)

      writes = ids.filter_map do |id|
        row = rows[id]
        walks = stored[id] || []
        walk = walks.first
        now = fingerprint(walk&.mentor_id, walk&.status, walk&.notes)

        if row.malformed
          row_errors[id] = "This row could not be read, so it shows what is saved now. Make your change again, then save."
        elsif !row.edited? || row.fingerprint == now
          # Left as drawn, or already what is stored: nothing to write.
        elsif row.was != now
          conflicts << id
          row_errors[id] = "Someone else saved this Cheetah Cub after you opened the page. The row shows their " \
                           "save. Make your change again, then save."
        elsif (message = row_error(id, row, allowed, walk&.mentor_id))
          row_errors[id] = message
        else
          next [row, walks]
        end
        nil
      end
      raise ActiveRecord::Rollback if row_errors.any?

      writes.each do |row, walks|
        case sync(row, walks, shift.year)
        when :saved then saved += 1
        when :cleared then cleared += 1
        end
      end
    end
    Result.new(row_errors:, saved_count: saved, cleared_count: cleared, conflicts:)
  end

  # Restore a Cub who passed to active, and revoke the Cheetah Cub position
  # (owner, 2026-11-28). The page is stale by definition, so everything is
  # read again with the person locked. Saving the status is what carries it
  # out: Person's callback runs PersonStatusManagement. The congratulations
  # are queued once the transaction has committed.
  #
  # @param by [Person] who is graduating them, for the mail log
  # @return [Person, nil] nil when refused
  def graduate!(shift, person_id, by:)
    return unless shift.graduating?

    slot = shift.slot
    person = Person.transaction do
      candidate = Person.where(id: person_id, status: GRADUATE_FROM).lock.first
      next unless candidate && PersonSlot.exists?(slot_id: slot.id, person_id: candidate.id)
      next unless walk_rows([candidate.id], shift.year)[candidate.id]&.first&.status == PersonMentor::STATUS_PASS

      candidate.status = Person::ACTIVE
      candidate.audit_reason = GRADUATION_REASON
      candidate.save!(validate: false)
      PersonPosition.remove_ids_from_person(candidate.id, [Position::CHEETAH_CUB], GRADUATION_REASON)
      candidate
    end
    CheetahCubGraduationJob.set(wait: CONGRATULATE_AFTER).perform_later(person.id, by&.id) if person
    person
  end

  def build(slots, year)
    return [] if slots.empty?

    # Shifts that begin together are listed oldest first. Sorted by begins
    # alone, MariaDB settles the tie by the id's bytes, low byte first: 256
    # came before 255.
    cheetah_slots = Slot.for_year(year).for_position(Position::CHEETAH).ordered_by_begins.order(:id).to_a
    sign_ups = PersonSlot.where(slot_id: (slots + cheetah_slots).map(&:id)).includes(:person)
                         .select(&:person).group_by(&:slot_id)
                         .transform_values { |rows| rows.map(&:person).sort_by { |person| person.callsign.to_s.downcase } }
    cub_ids = slots.flat_map { |slot| (sign_ups[slot.id] || []).map(&:id) }.uniq
    walks = walk_rows(cub_ids, year).transform_values(&:first)
    graduated = graduated_ids(cub_ids, year)

    slots.map do |slot|
      overlapping = cheetah_slots.select { |cheetah| cheetah.begins < slot.ends && cheetah.ends > slot.begins }
      cheetah_sign_ups = overlapping.each_with_object({}) do |cheetah_slot, by_person|
        (sign_ups[cheetah_slot.id] || []).each { |person| (by_person[person.id] ||= []) << cheetah_slot }
      end
      cheetahs = overlapping.flat_map { |cheetah| sign_ups[cheetah.id] || [] }.uniq(&:id)
      cubs = (sign_ups[slot.id] || []).map do |person|
        Cub.new(person:, walk: walks[person.id],
                graduated: person.status == Person::ACTIVE && graduated.include?(person.id))
      end
      Shift.new(slot:, cubs:, cheetah_slots: overlapping, cheetahs:, cheetah_sign_ups:)
    end
  end

  # Each person's Cub walk rows for the year, oldest first. A Cub has one;
  # the oldest stands for them should there be more (sync removes the rest).
  def walk_rows(person_ids, year)
    return {} if person_ids.empty?

    PersonMentor.where(person_id: person_ids, mentor_year: year, position_id: Position::CHEETAH_CUB)
                .includes(:mentor).order(:id).group_by(&:person_id)
  end

  # Who among them this page restored to active in the year: the status
  # history rows graduate! leaves.
  def graduated_ids(person_ids, year)
    return Set.new if person_ids.empty?

    PersonStatus.where(person_id: person_ids, new_status: Person::ACTIVE, reason: GRADUATION_REASON)
                .where_year("created_at", year).distinct.pluck(:person_id).to_set
  end

  def row_error(person_id, row, allowed, stored_mentor_id)
    return "Pick a result from the list." unless PersonMentor::ALPHA_STATUSES.include?(row.status)
    return "Notes can be at most #{NOTES_MAX.to_fs(:delimited)} characters." if row.notes.length > NOTES_MAX

    if row.mentor_id.nil?
      return if row.clear?

      return "Pick a Cheetah before recording a result or notes, or set the result to Pending and clear the notes."
    end
    return "A Cheetah Cub cannot be their own Cheetah." if row.mentor_id == person_id
    # The Cheetah already stored stays allowed: someone can lose the position
    # after a walk, and saving their row again must not fail.
    return if allowed.include?(row.mentor_id) || row.mentor_id == stored_mentor_id

    "That person does not hold the Mentor - Cheetah position. Pick a Cheetah from the list."
  end

  # Write one changed row over the Cub's stored walks, read inside the
  # transaction. @return [Symbol, nil] :saved, :cleared, or nil for nothing
  def sync(row, walks, year)
    walk, *extras = walks
    # One Cub, one Cheetah: any other row for the year goes.
    (row.clear? ? walks : extras).each do |record|
      record.audit_reason = "cheetah assignment removed"
      record.destroy!
    end
    return (:cleared if walks.any?) if row.clear?

    # position_id is always named: the column defaults to Alpha.
    walk ||= PersonMentor.new(person_id: row.person_id, mentor_year: year, position_id: Position::CHEETAH_CUB)
    walk.assign_attributes(mentor_id: row.mentor_id, status: row.status, notes: row.notes.presence)
    walk.audit_reason = "cheetah assignment"
    walk.save!
    :saved
  end

  private_class_method :build, :walk_rows, :graduated_ids, :row_error, :sync
end
