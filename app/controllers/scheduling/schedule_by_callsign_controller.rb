# frozen_string_literal: true

# Every shift sign-up of an event year, grouped by callsign (Ember
# reports/schedule-by-callsign port). The roster drills down into one person's
# shifts, as its timesheet sibling does -- upstream stacked eight hundred people
# onto one page as accordions.
class Scheduling::ScheduleByCallsignController < ApplicationController
  include CsvExportConcern
  include CallsignStatusFilterConcern

  layout "scheduling"

  # Upstream SlotPolicy: the before hook admits Admin and Edit Slots, and
  # report() admits Event Management. The same triple the Flake Report spells --
  # it hangs off this same policy, and reading the before hook is the only way
  # to see that Edit Slots ever reaches report() at all.
  authorize_role [Role::ADMIN, Role::EDIT_SLOTS, Role::EVENT_MANAGEMENT],
                 message: "Admin, Edit Slots, or Event Management role required " \
                          "to view the schedule by callsign."

  # Upstream's own YearSelect floor.
  self.year_floor = 2008

  # One wording for "no such person" and for a person with nothing to show, so
  # the two cannot be told apart from the outside.
  PERSON_NOT_FOUND = "The person could not be found."

  before_action :setup_year
  before_action :set_person, only: :person

  def index
    @report = ScheduleByCallsignReport.summary(year: @year)

    respond_to do |format|
      format.html do
        # Assigned for the select, which orders its options by the whole
        # roster's counts so they do not reshuffle as the callsign filter
        # changes. filter_params reads the same memo, in either order.
        @status_counts = status_counts
        @filter_params = filter_params

        # Narrowed in two steps rather than filtering the whole roster twice:
        # the status labels describe exactly this set, and the roster below is
        # that same set with the chosen status kept. filtered_people ignores a
        # filter it is not given, so the second pass re-applying the callsign
        # would be a no-op -- it is handed the whole set for readability.
        matching = filtered_people(@report, @filter_params.except(:status))
        @matching_status_counts = count_by_status(matching)
        @people = filtered_people(matching, @filter_params)
      end

      format.csv do
        send_csv(summary_csv_rows(@report), filename: "#{@year}-schedule-by-callsign.csv")
      end
    end
  end

  def person
    @detail = ScheduleByCallsignReport.person(year: @year, person_id: @person.id)
    return if hidden_person_redirect

    respond_to do |format|
      format.html
      format.csv do
        send_csv(person_csv_rows(@detail),
                 filename: "#{@year}-#{@person.callsign.parameterize}-schedule.csv")
      end
    end
  end

  private

  def set_person
    @person = Person.find_by(id: params[:person_id])
    return if @person

    redirect_to scheduling_schedule_by_callsign_path(year: @year), error: PERSON_NOT_FOUND
  end

  # Edit Slots reads this report but is deliberately NOT in
  # PersonConcern::VIEW_ROLES, so /person/:id is closed to them. This page must
  # not become that page by another name: an id with no sign-ups is not on the
  # roster, so reaching it means typing the URL, and rendering it would put the
  # callsign in the heading and confirm the account exists. Turned back with the
  # same wording a missing id gets, so the two cannot be told apart.
  #
  # Only for a reader who cannot open person pages anyway. For everyone else an
  # empty year is a true and useful page -- and bouncing them would break the
  # year selector, which is how a reader asks "did they ranger in 2019?".
  def hidden_person_redirect
    return false if Current.has_role?(PersonConcern::VIEW_ROLES)
    return false if @detail.slots.any?

    redirect_to scheduling_schedule_by_callsign_path(year: @year), error: PERSON_NOT_FOUND
    true
  end

  # CallsignStatusFilterConcern reads the status vocabulary off this. The CSV
  # is deliberately not filtered: it exports the whole roster, which is what
  # its button says.
  def filter_roster = @report

  # The roster's own columns. Upstream has no export at all; this one carries
  # what the roster shows so a reader can sort by hours, which the page does not.
  #
  # NOT getlocal, though the sibling exports spell it that way. getlocal re-reads
  # the value in the host's zone, which for a shift near midnight names the day
  # before -- so the roster read "Feb 17" while the export button beside it wrote
  # "Feb 16" for that same row. An export is the page in another format, and the
  # two have to agree; Time.zone is what every rendered surface here shows.
  def summary_csv_rows(people)
    # "Begins"/"Ends", matching the person export's columns: the two dates bound
    # the person's event, so the second one is when their last shift LEAVES, not
    # when it starts. A column headed "Last Shift" holding an end time is a
    # number a reader would quietly misread.
    rows = [["Callsign", "Status", "Shifts", "Hours",
             "First Shift Begins", "Last Shift Ends"]]

    people.each do |row|
      rows << [row.callsign, row.person_status, row.shift_count,
               helpers.hour_format(row.total_duration),
               row.first_begins.iso8601, row.last_ends.iso8601]
    end

    rows
  end

  # One row per shift, in the order the page lists them.
  def person_csv_rows(detail)
    rows = [["Callsign", "Status", "Shift Begins", "Shift Ends", "Duration",
             "Description", "Position", "Position Active"]]

    detail.slots.each do |slot|
      # position, alone, keeps its nil guard: position_id is NOT NULL, but the
      # Laravel-shared schema carries no foreign keys, so the row it names can
      # be gone.
      #
      # Time.zone rather than getlocal, for the reason given above the roster
      # export: this file has to name the same day the table above it does.
      rows << [@person.callsign, @person.status,
               slot.begins.iso8601, slot.ends.iso8601,
               helpers.hour_format(slot.duration),
               slot.description,
               slot.position&.title,
               # Blank, not "N", when the position row is gone: "N" is a claim
               # that the position is retired, and a reader sorting on this
               # column would file every unknown under genuine retirements.
               slot.position ? (slot.position.active ? "Y" : "N") : nil]
    end

    rows
  end
end
