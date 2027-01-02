# frozen_string_literal: true

# What another server asks the Clubhouse through /infrastructure/query
# (Infrastructure::QueryController). Today that is the radio server: who holds
# the radio that is transmitting, and which radios are out.
#
# The year is always the caller's, never Current.year, and nothing is written.
module InfrastructureQuery
  module_function

  # Who holds the radio of that barcode, the shift they are on and who they
  # walk with. All three keys are always there, nil where there is nothing to
  # say: an unknown barcode reads like a radio nobody has checked out.
  def radio_holder(barcode, year)
    id, callsign = open_radio_checkouts(year).where(asset: { barcode: }).joins(:person)
                                             .order(checked_out: :desc, id: :desc)
                                             .pick(:person_id, Person.arel_table[:callsign])
    return { person: nil, shift: nil, pod: nil } unless id

    shift = Timesheet.find_person_on_duty(id, year)
    {
      person: { id:, callsign: },
      shift: shift && { position_id: shift.position_id, position_title: shift.position.title, on_duty: shift.on_duty },
      pod: shift && pod(id, shift, year)
    }
  end

  # The barcode of every radio that is out, sorted.
  def checked_out_radios(year)
    barcode = Asset.arel_table[:barcode]
    open_radio_checkouts(year).distinct.order(barcode).pluck(barcode)
  end

  # The checkouts of the year's radios that nobody has checked back in.
  def open_radio_checkouts(year)
    PersonAsset.joins(:asset)
               .where(checked_in: nil, asset: { type: Asset::TYPE_RADIO, year: })
               .where_year("person_asset.checked_out", year)
  end

  # The pod the person walks in on this shift, with everyone else in it who is
  # on duty, in two queries however many they are.
  #
  # By the rule the pod boards use (CruiseDirectionBoard, AlphaPodBoard): only
  # removed_at ends a membership, and a pod belongs to the shift of its slot.
  # left_at and timesheet_id are not read. A Resume, a split, a second pod on
  # one entry and a pod joined before signing in all leave them wrong, and so
  # does a row the Laravel side wrote.
  #
  # Almost nobody is ever removed from a pod, so the slot is what tells this
  # walk from last week's. Theirs is a pod whose slot the shift overlaps: it
  # ends after they signed in, and has begun or begins within the hour. Of
  # several, the one whose slot begins latest, then the newest membership.
  # Never a mentor pod: mentors share one but walk apart, whatever position
  # each is signed in to.
  #
  # A partner is anyone else in the pod with an open entry that began before
  # its slot ended. The slot's clock is read as CruiseDirectionBoard.covering
  # and Slot#has_started read it, as stored.
  def pod(person_id, shift, year)
    slot = Slot.arel_table
    id, ends = PersonPod.current.joins(pod: :slot).where(person_id:)
                        .where.not(pod: { type: Pod::TYPE_MENTOR })
                        .where(slot: { begins: ..(Current.time + CruiseDirectionBoard::PRIOR_SHIFT_CUTOFF) })
                        .where(slot[:ends].gt(shift.on_duty))
                        .order(slot[:begins].desc, id: :desc).pick(:pod_id, slot[:ends])
    return unless id

    on_duty = Timesheet.on_duty_now.for_year(year).where(on_duty: ...ends).select(:person_id)
    others = PersonPod.current.where(pod_id: id, person_id: on_duty).where.not(person_id:)
    partners = Person.where(id: others.select(:person_id)).order(:callsign).pluck(:id, :callsign)
    { id:, partners: partners.map { |partner_id, callsign| { id: partner_id, callsign: } } }
  end
end
