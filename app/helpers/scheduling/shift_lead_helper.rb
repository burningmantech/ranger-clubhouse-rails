# frozen_string_literal: true

# Naming and formatting for the Shift Lead Report.
#
# Helper names are one global namespace in Rails, so everything here is
# shift_lead_-prefixed.
module Scheduling::ShiftLeadHelper
  # The filter and sort tokens live here, with their labels, rather than on the
  # controller: a helper constant naming a controller constant is resolved at
  # load time, and a helper/controller pair naming each other that way deadlocks
  # both autoloads. The controller reads these inside methods, at request time.

  # Years is a floor rather than a band -- "who has at least this much
  # experience" is the question a shift lead actually asks. 1+ is not the no-op
  # it looks like: it drops the Rangers with no prior years at all.
  YEARS_LABELS = {
    "1" => "1 or more years",
    "2" => "2 or more years",
    "5" => "5 or more years",
    "10" => "10 or more years"
  }.freeze

  # One control for the protocol and the insurance, because they answer one
  # question -- may this Ranger take a rig out. Two selects could not offer
  # "blacklisted" without saying it twice.
  VEHICLE_GTR = "gtr"
  VEHICLE_VEH = "veh"
  VEHICLE_BOTH = "both"
  VEHICLE_BLACKLISTED = "blacklisted"

  # Words, not the roster's codes: the table's ANY is the phone's VEH, and its
  # GTR leaves out the insured, whom the protocol filter finds.
  VEHICLE_LABELS = {
    VEHICLE_GTR => "Signed the Vehicle Use Protocol",
    VEHICLE_VEH => "Has org insurance",
    VEHICLE_BOTH => "Signed the protocol and has org insurance",
    VEHICLE_BLACKLISTED => "Vehicle blacklisted"
  }.freeze

  SORT_DEFAULT = "default"
  SORT_GENDER = "gender"
  SORT_YEARS = "years"
  SORT_CALLSIGN = "callsign"

  # No "All" entry: every roster is ordered somehow. The default is the report's
  # own order, which upstream defines and this page does not second-guess.
  SORT_LABELS = {
    SORT_DEFAULT => "Position (default)",
    SORT_GENDER => "Gender",
    SORT_YEARS => "Years rangered",
    SORT_CALLSIGN => "Callsign"
  }.freeze

  # The rosters, in the order the page and the print sheet show them. Each has
  # its own sort, so the reader can put the deployable roster in callsign order
  # while the admin one stays in position order.
  ROSTER_TITLES = {
    dirt: "Deployable Rangers",
    special: "Special Teams",
    command: "Admin and Staff Rangers"
  }.freeze

  FILTER_CHIP_LABELS = {
    years: "Years",
    position: "Position",
    gender: "Gender",
    vehicle: "Vehicle",
    start_time: "Shift Start"
  }.freeze

  # The least the printed legend shows of a title too long for its column.
  LEGEND_CHARS = 15

  EVENT_PERIOD_LABELS = {
    EventDate::PRE_EVENT_OPS => "Pre-Event",
    EventDate::EVENT_WEEK_OPS => "Event Week",
    EventDate::POST_EVENT_OPS => "Post-Event"
  }.freeze

  # The shift periods by their length in hours, in the order the day runs. The
  # first of each starts at midnight.
  SHIFT_PERIODS = {
    6 => %w[Graveyard Morning Afternoon Swing],
    8 => %w[Grave Day Evening]
  }.freeze

  # The shift select's options, each shift followed by its shift period and its
  # event period.
  #
  # A shift belongs to the period its midpoint is in. The overnight shifts start
  # minutes before gate opens and before the event ends, so going by the start
  # would file six hours of event week under Pre-Event. A year with no event
  # dates recorded has no event period to name.
  def shift_lead_shift_options(shifts, event_dates)
    cruise_direction_shift_option_groups(shifts) do |shift|
      midpoint = shift.begins + (shift.duration / 2)
      event_period = EVENT_PERIOD_LABELS.fetch(event_dates.ops_period_at(midpoint)) if event_dates
      periods = [shift_lead_shift_period(shift), event_period].compact

      "(#{periods.join(" · ")})" if periods.any?
    end
  end

  # "Morning" for a shift inside 05:45 - 12:15, "Day" for one inside 07:45 - 16:15,
  # and so on around the clock: each period runs from 15 minutes before its mark to
  # 15 minutes after the next. Nil for a shift of any other length (6 or 8 hours,
  # and up to 30 minutes more), or that straddles two periods.
  def shift_lead_shift_period(shift)
    hours, names = SHIFT_PERIODS.find { |length, _| (shift.duration - length.hours.to_i).between?(0, 30.minutes.to_i) }
    return unless hours

    mark = shift.begins + 15.minutes
    index = mark.hour / hours
    names[index] if shift.ends <= mark.change(hour: index * hours) + hours.hours + 15.minutes
  end

  # Which rosters the page shows.
  #
  # Filtering by position collapses the page to the one roster that position
  # belongs to. A position lives on exactly one roster, so the other two could
  # only ever read "0 of N — no one matches the current filters": two panels of
  # noise on either side of the one answer that was asked for.
  #
  # The roster is chosen by where the position lives in the UNFILTERED report,
  # not by which list still has rows. A position filter combined with a gender
  # filter can empty every list, and the reader still needs to see which roster
  # they were asking about rather than a page with no rosters on it at all.
  def shift_lead_visible_rosters(rosters, filter_params)
    position = filter_params[:position]
    return rosters if position == UiComponents::FilterBarHelper::ALL_FILTER

    rosters.select { |roster|
      roster[:all].any? { |ranger| ranger.position_full_title == position }
    }
  end

  # --- filter chrome --------------------------------------------------------

  # What the page is reporting on, plus every sort: the parts of the query
  # string that are not filters and must survive a chip being removed, a filter
  # being applied, or a sort being changed. Without these a chip's remove link
  # would drop the reader back on the empty picker.
  # A sort left in the report's own order is left out of the URL entirely --
  # it is the default, so naming it says nothing and puts three dead parameters
  # on every chip, every clear-all link and the Print button.
  # `mode` is resolved from @on_duty_mode rather than echoed from params: the
  # raw value is whatever the query string said, and `?mode[x]=1` hands us an
  # ActionController::Parameters that survives `.presence` and then raises
  # UnfilteredParameters the moment a route helper calls to_query on it -- a 500
  # on every URL this builds. The sibling slot_id parameter is hardened the same
  # way in the controller.
  def shift_lead_context_params(filter_params)
    sorts = filter_params.slice(*shift_lead_sort_keys).reject { |_key, value| value == SORT_DEFAULT }
    mode = Scheduling::ShiftLeadController::ON_DUTY_MODE if @on_duty_mode

    { year: @year, mode: mode, slot_id: @slot&.id }.merge(sorts).compact
  end

  # Everything the page is currently showing: what it reports on, how each
  # roster is ordered, and what is narrowing it. Every link and form that must
  # survive a navigation builds from this one place -- a control that assembles
  # its own URL silently drops whichever half it forgot.
  def shift_lead_all_params(filter_params)
    return { year: @year, slot_id: @slot&.id }.compact if filter_params.blank?

    shift_lead_context_params(filter_params)
      .merge(UiComponents::FilterBarHelper.active_filters(filter_params.except(*shift_lead_sort_keys)))
  end

  # The same values as hidden fields, for the forms that submit a bare GET.
  #
  # id: nil on every one of them -- this page carries four GET forms (the shift
  # picker, the filter panel and a sort control per roster) and a hidden field
  # defaults its id from its name, so without this the year field alone would
  # appear four times under one id and Turbo's morph could silently drop it.
  def shift_lead_carried_fields(values, except: [])
    safe_join(values.except(*except).map { |name, value|
      hidden_field_tag(name, value, id: nil)
    })
  end

  def shift_lead_filter_chips(filter_params)
    active = UiComponents::FilterBarHelper.active_filters(filter_params.except(*shift_lead_sort_keys))
    context = shift_lead_context_params(filter_params)

    filter_chips(active, FILTER_CHIP_LABELS,
                 value_label: ->(key, value) { shift_lead_filter_value_label(key, value) }) do |remaining, _key|
      scheduling_shift_lead_path(**context, **remaining)
    end
  end

  # The chip says what was chosen, not the token that was submitted.
  def shift_lead_filter_value_label(key, value)
    case key
    when :years then YEARS_LABELS.fetch(value, value)
    when :vehicle then VEHICLE_LABELS.fetch(value, value)
    else value
    end
  end

  # The filter bar's count slot, blank until something is narrowed: each
  # roster's heading already counts an unfiltered page.
  #
  # The empty shift is checked before the empty result: a shift no one signed up
  # for is not a filter miss, and blaming the filters sends the reader hunting
  # for one to clear that was never set. The rosters below draw the same
  # distinction on `total.positive?`.
  def shift_lead_summary_count(shown:, total:)
    return (@on_duty_mode ? "No one is on duty right now" : "No one has signed up for this shift") if total.zero?
    return "No one matches the current filters" if shown.zero?
    return if shown == total

    "Showing #{shown} of #{pluralize(total, "person")}"
  end

  # Prefixed like everything else here: helper names are one global namespace,
  # and a bare `sort_keys` would be visible to every view in the app.
  def shift_lead_sort_keys = ROSTER_TITLES.keys.map { |section| :"sort_#{section}" }

  # The chips beside a callsign. Upstream tints a whole cell instead, which says
  # the same thing in colour alone -- unreadable in greyscale, to a colour-blind
  # reader, or through a screen reader -- and, being one cell, can only ever
  # show the first of the two.
  def shift_lead_chips(ranger)
    chips = []
    chips << ui_badge("GD", :success, title: "Qualified Green Dot") if ranger.green_dot
    chips << ui_badge("TS", :secondary, title: "Troubleshooter") if ranger.troubleshooter

    safe_join(chips, " ")
  end

  # The clock time a roster prints. Slot times are already stored as local wall
  # clock, so nothing converts them.
  def shift_lead_time(time) = time&.strftime(DateTimeHelper::HOUR_MINS)

  # The Vehicle column: the most this Ranger may take out. Org insurance covers
  # any vehicle, the signed protocol only a GTR, and a blacklisted person reads
  # BL whatever they have signed.
  def shift_lead_vehicle_cell(person)
    if person.gtr == :blacklisted || person.vehicle == :blacklisted
      ui_badge "BL", :error
    elsif person.vehicle == :yes
      ui_badge "ANY", :success
    elsif person.gtr == :yes
      ui_badge "GTR", :secondary
    else
      tag.span("none", class: "text-stone-muted")
    end
  end

  # The phone roster's answer to the Vehicle column, one badge per question.
  #
  # Both badges are always rendered, present or not: a chip shown only when the
  # answer is yes asks the reader to read meaning into a missing chip, which is
  # the absence-only failure the GD/TS chips were introduced to fix.
  #
  # The yes/no is carried by the badge's own TEXT, not by its icon: fa_icon sets
  # aria-hidden on every icon it renders, and a title: on a span that already
  # has text is not announced in browse mode -- so a bare "GTR" on both branches
  # reads identically to a screen reader, leaving the distinction to colour
  # alone. Below the lg breakpoint this block is the only rendering of the
  # roster, so there is no table cell saying "-" to fall back on.
  def shift_lead_vehicle_badge(status, label)
    case status
    when :blacklisted then ui_badge("#{label} -BL-", :error, icon: "ban", title: "Vehicle blacklisted")
    when :yes then ui_badge(label, :success, icon: "check")
    else ui_badge("No #{label}", :secondary, icon: "xmark")
    end
  end

  # The Availability column: how much of the shift period a sign-up covers.
  #
  # Both arrows carry the time the sign-up ENDS, by the owner's ruling
  # (2026-12-27): "> 20:15" starts after the period does and ends at 20:15.
  def shift_lead_availability(ranger)
    ends = shift_lead_time(ranger.ends)
    return "#{shift_lead_time(ranger.begins)} - #{ends}" if ranger.starts_late && ranger.ends_early
    return "> #{ends}" if ranger.starts_late
    return "< #{ends}" if ranger.ends_early

    ui_badge "full shift", :success
  end

  # The same answer in the phone card, where the live report's two columns share
  # a line.
  def shift_lead_window(ranger)
    return shift_lead_availability(ranger) unless ranger.on_duty

    "#{shift_lead_time(ranger.on_duty)} (#{hour_minute_format(ranger.duration)})"
  end

  # The Green Dot counts in the deployable roster's title: the shift's, filtered
  # or not. That roster holds the Green Dot lines too, so they are part of its
  # own count, not on top of it. About This Report says so.
  def shift_lead_green_dot_counts(report)
    [pluralize(report.green_dot_total, "Total Green Dot"), pluralize(report.green_dot_females, "Female Green Dot")]
  end

  # A roster's title and its counts, a badge each with a bullet between them.
  # ui_section's own badge: takes one. The counts have a line of their own below
  # lg. A bullet stays with the badge before it, so no line starts with one.
  def shift_lead_roster_title(title, counts)
    *others, last = counts.map { |count| ui_badge(count, :secondary, size: "base", class: "my-0.5") }
    others.map! { |badge| tag.span(safe_join([badge, " ·"]), class: "whitespace-nowrap") }

    safe_join([title, tag.span(safe_join([*others, last], " "), class: "block lg:inline")], " ")
  end

  # A button and the slide-out it opens, the way the filter bar draws its own.
  def shift_lead_slide_out(id, title, label, variant, icon: nil, **options, &block)
    tag.div(data: { controller: "dialog" }) do
      safe_join([
                  button_action(label, variant, **options, icon:, icon_type: :solid,
                                                aria: { haspopup: "dialog", controls: id },
                                                data: { action: "dialog#open" }),
                  modal(id:, placement: "end", on_demand: true) { |m| m.title(title) + m.body(&block) }
                ])
    end
  end

  # How many characters of a full title the printed legend makes room for: the
  # fewest that still tell every title from the rest ("Deep Desert Patrol D",
  # "... L", "... M"), so the sheet fits as many columns as it can and what it
  # cuts off is never the part that matters.
  def shift_lead_legend_chars(legend)
    titles = legend.filter_map { |short_title, full_title| full_title unless short_title == full_title }
    longest = titles.map(&:size).max.to_i

    ([longest, LEGEND_CHARS].min..longest).find { |chars| titles.uniq { |title| title.first(chars) }.size == titles.size } ||
      longest
  end

  # The last roster columns, which are the one place the two flavours of the
  # report differ.
  def shift_lead_roster_headings(on_duty) = on_duty ? ["On Duty", "Duration"] : ["Availability"]

  # Sign-ups are counted per roster, so a roster's own heading says how many --
  # and, while a filter is narrowing it, how many of how many. NONE is reserved
  # for a roster that is genuinely empty; a roster filtered down to no one says
  # "0 of 35" instead, because those two want different things done about them.
  def shift_lead_roster_count(rangers, on_duty, total: nil)
    total ||= rangers.size
    return "none" if total.zero?

    shown = (rangers.size == total) ? pluralize(rangers.size, "person") : "#{rangers.size} of #{total}"

    "#{shown} #{on_duty ? "on duty" : "scheduled"}"
  end
end
