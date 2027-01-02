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
      pod: shift && pod(id, shift)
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

  # The pod the person joined on this shift and is still in, with everyone else
  # still in it, in two queries however many they are. Mentors share a pod but
  # walk apart, so a Mentor shift has none.
  def pod(person_id, shift)
    return if shift.position_id == Position::MENTOR

    id = PersonPod.current.where(person_id:, timesheet_id: shift.id, left_at: nil).order(id: :desc).pick(:pod_id)
    return unless id

    others = PersonPod.current.where(pod_id: id, left_at: nil).where.not(person_id:)
    partners = Person.where(id: others.select(:person_id)).order(:callsign).pluck(:id, :callsign)
    { id:, partners: partners.map { |partner_id, callsign| { id: partner_id, callsign: } } }
  end
end
