# frozen_string_literal: true

# The callsign-contains + person-status filter shared by the roster pages keyed
# on a person row (Timesheets by Callsign, Timesheet Totals, Schedule by
# Callsign). Timesheet by Position filters a different shape of row (title +
# active) and does not use this.
#
# The including controller defines filter_roster: the whole roster the status
# vocabulary is read from.
module CallsignStatusFilterConcern
  extend ActiveSupport::Concern

  private

  # Only the filters actually narrowing the roster, so the chips and the
  # clear-all link agree about what is applied.
  #
  # The status is checked against the statuses the roster actually holds. The
  # select is built from those same statuses, so an unrecognised one -- a stale
  # bookmark, a typo -- would otherwise draw a chip claiming to narrow the
  # roster to no one while the select beside it still read "All". The
  # vocabulary is derived in here, off the whole roster: checked against the
  # callsign-narrowed counts, a valid status would silently reset to "all"
  # whenever the callsign filter had narrowed that status away.
  #
  # string_param first, so the status is trimmed and type-checked before the
  # lookup -- known_filter compares with include?, and " active " matches
  # nothing, which would silently drop a filter the reader can see they set.
  def filter_params
    UiComponents::FilterBarHelper.active_filters(
      callsign: string_param(:callsign),
      status: UiComponents::FilterBarHelper.known_filter(string_param(:status), status_counts.keys)
    )
  end

  # Memoized: the roster is counted by status for the select's ordering, and
  # again through filter_params for the vocabulary it validates against.
  def status_counts
    @status_counts ||= count_by_status(filter_roster)
  end

  def count_by_status(people)
    people.group_by(&:person_status).transform_values(&:size)
  end

  # Filtered in Ruby: the roster is already loaded in full to total it, and a
  # second trip to the database could only disagree with the totals on screen.
  #
  # Filters arrive as an argument rather than off an ivar so the caller can ask
  # for a partial set -- the status counts need the roster narrowed by
  # everything except status.
  def filtered_people(people, filters)
    callsign = filters[:callsign]&.downcase
    status = filters[:status]

    people.select do |row|
      (callsign.nil? || row.callsign.downcase.include?(callsign)) &&
        (status.nil? || row.person_status == status)
    end
  end
end
