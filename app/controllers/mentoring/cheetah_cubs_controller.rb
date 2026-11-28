# frozen_string_literal: true

# Mentoring › Cheetah Cubs. The index lists a year's Cheetah Cub shifts with
# who signed up for each and the Cheetahs signed up beside them; show is one
# shift, where each Cub is paired with one Cheetah and the result and notes
# are recorded; save writes that shift, and its Graduate buttons restore a Cub
# who passed to active status. See CheetahCubs.
class Mentoring::CheetahCubsController < ApplicationController
  layout "mentoring"

  before_action :setup_year
  before_action :load_shift, only: %i[show save]

  authorize_role [Role::ADMIN, Role::MENTOR_INTERFACE, Role::MENTOR_INTERFACE_EVENT],
                 message: "Admin or Mentor role required to manage Cheetah Cubs."

  # The first year with Cheetah Cub shifts.
  self.year_floor = 2011

  ROW_FIELDS = %i[mentor_id status notes was].freeze

  def index
    @shifts = CheetahCubs.shifts_for_year(@year)
  end

  def show; end

  # A clean save comes back to the shift (post, redirect, get). A refused one
  # re-renders it at 422, because Turbo drops a 200 response to a form
  # submission: the shift is read again, so the page shows what is stored now,
  # with the rows the reader changed drawn as typed -- but not a row someone
  # else saved meanwhile, which shows their save. A Graduate button is a
  # second submit of the same form: the shift is saved first, so nothing typed
  # is lost, and a refused save graduates no one.
  def save
    rows = submitted_rows
    @result = CheetahCubs.record!(@shift, rows)
    unless @result.ok?
      @shift = CheetahCubs.for_slot(@slot)
      @typed = rows.select { |id, row| row.edited? && @result.conflicts.exclude?(id) }
      return render(:show, status: :unprocessable_entity)
    end
    return graduate if params[:graduate].present?

    redirect_to shift_path, success: helpers.cheetah_cub_saved_message(@result)
  end

  private

  # The shift is read again first: graduate! decides on what is stored, and
  # the answer to a refusal names the Cub as they stand now.
  def graduate
    shift = CheetahCubs.for_slot(@slot)
    cub = shift.cubs.find { |entry| entry.person.id == IdList.id(params[:graduate]) }
    person = CheetahCubs.graduate!(shift, cub.person.id, by: current_user) if cub
    wait = CheetahCubs::CONGRATULATE_AFTER.in_minutes.to_i

    if person
      redirect_to shift_path, success: "#{person.callsign} graduated to active. A congratulations email goes out " \
                                       "in #{wait} minutes."
    elsif cub&.graduated?
      # A second submit of a Graduate that had already gone through.
      redirect_to shift_path, success: "#{cub.person.callsign} has already graduated to active."
    else
      saved = " #{helpers.cheetah_cub_saved_message(@result)}" if @result.changed?
      redirect_to shift_path, error: "#{cub ? cub.person.callsign : "No one"} was not graduated. Graduating needs a " \
                                     "saved result of Passed, a status of retired, and a shift of this year that " \
                                     "has started.#{saved}"
    end
  end

  # Found in any year, inactive or not: a shift page belongs to its own year,
  # so a bookmarked link keeps meaning the same shift.
  def load_shift
    @slot = Slot.for_position(Position::CHEETAH_CUB).find_by(id: params[:slot_id])
    return @shift = CheetahCubs.for_slot(@slot) if @slot

    redirect_to mentoring_cheetah_cubs_path(year: @year),
                error: "That shift is not a Cheetah Cub shift. Pick a shift from the list."
  end

  def shift_path = mentoring_cheetah_cubs_shift_path(@slot)

  # The roster arrives as cubs[<person id>][mentor_id|status|notes|was], `was`
  # being the row as the page drew it (CheetahCubs::Cub#fingerprint). It comes
  # off the wire, so every level is checked: a row in any other shape is
  # malformed, never a request to clear.
  def submitted_rows
    rows = params[:cubs]
    return {} unless rows.respond_to?(:each_pair)

    rows.each_pair.filter_map do |person_id, attributes|
      id = IdList.id(person_id)
      next unless id

      # permit drops a field that is not plain text, and the count then says so.
      values = attributes.respond_to?(:permit) ? attributes.permit(*ROW_FIELDS).to_h : {}
      mentor = values[:mentor_id]
      malformed = values.size != ROW_FIELDS.size || (mentor.present? && IdList.id(mentor).nil?)
      next [id, CheetahCubs::Row.new(person_id: id, malformed: true)] if malformed

      [id, CheetahCubs::Row.new(person_id: id, mentor_id: IdList.id(mentor), status: values[:status],
                                notes: CheetahCubs.clean(values[:notes]), was: values[:was])]
    end.to_h
  end
end
