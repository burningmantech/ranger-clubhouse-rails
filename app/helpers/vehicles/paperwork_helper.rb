# frozen_string_literal: true

# Cell rendering for the vehicle paperwork audit.
module Vehicles::PaperworkHelper
  APPROVAL_OPTIONS = [
    UiComponents::FilterBarHelper::ALL_FILTER_OPTION,
    ["Approved", VehiclePaperworkReport::APPROVED],
    ["Not approved", VehiclePaperworkReport::NOT_APPROVED]
  ].freeze

  ELIGIBLE_OPTIONS = [
    UiComponents::FilterBarHelper::ALL_FILTER_OPTION,
    ["Eligible", VehiclePaperworkReport::ELIGIBLE],
    ["Not eligible", VehiclePaperworkReport::NOT_ELIGIBLE]
  ].freeze

  # Shared labels for the filter panel and removable chips so the two agree.
  FILTER_LABELS = {
    mvr_approval: "Motor Vehicle Record approval",
    mvr_eligible: "Motor Vehicle Record eligible",
    mvr_team: "Motor Vehicle Record team",
    mvr_position: "Motor Vehicle Record position",
    pvr_approval: "Personal vehicle agreement",
    pvr_eligible: "Personal vehicle eligible",
    pvr_team: "Personal vehicle team",
    pvr_position: "Personal vehicle position",
    callsign: "Callsign"
  }.freeze

  def paperwork_title_options(titles)
    [UiComponents::FilterBarHelper::ALL_FILTER_OPTION] + titles.map { |title| [title, title] }
  end

  # rassoc searches [label, value] pairs by value so chips show the picker's label.
  def paperwork_filter_value_label(key, value)
    case key
    when :mvr_approval, :pvr_approval then APPROVAL_OPTIONS.rassoc(value)&.first
    when :mvr_eligible, :pvr_eligible then ELIGIBLE_OPTIONS.rassoc(value)&.first
    end || value
  end

  def paperwork_filter_chips(filters, year)
    filters.map do |key, value|
      { label: "#{FILTER_LABELS.fetch(key, key.to_s.humanize)}: #{paperwork_filter_value_label(key, value)}",
        url: vehicles_paperwork_path(filters.except(key).merge(year:)) }
    end
  end

  # Yes/no cells carry an icon as well as a color so gaps stay scannable.
  def paperwork_flag(value, label)
    return ui_badge(label, :success, icon: "circle-check", icon_type: :solid) if value

    tag.span(safe_join([fa_icon("circle-xmark", :regular), "No"]),
             class: "inline-flex items-center gap-2 text-stone-muted")
  end

  def paperwork_detail_id(row) = "paperwork-detail-#{row.person.id}"

  # Collapsed counts across both MVR and personal vehicle sources. Every chip
  # keeps its slot at zero so the column stays scannable down the table.
  def paperwork_source_counts(row)
    teams = row.mvr_teams | row.pvr_teams
    positions = row.mvr_positions | row.pvr_positions
    manual = row.mvr_manual || row.pvr_manual

    [[pluralize(teams.size, "team"), teams.any?],
     [pluralize(positions.size, "position"), positions.any?],
     [pluralize(row.mvr_signups.size, "sign-up"), row.mvr_signups.any?],
     [manual ? "Manual" : "No manual", manual]]
  end

  def paperwork_why_toggle(table, row)
    counts = paperwork_source_counts(row)

    table.detail_row_toggle(paperwork_count_chips(counts),
                            id: paperwork_detail_id(row),
                            name: "Why #{row.callsign} is eligible: " \
                                  "#{counts.map(&:first).join(", ")}",
                            class: "flex-wrap justify-start")
  end

  def paperwork_count_chips(counts)
    chips = counts.map { |label, _present| ui_badge(label, :secondary) }
    safe_join(chips)
  end

  def paperwork_detail_group(title, &block)
    tag.div(class: "min-w-52") do
      safe_join([tag.h4(title, class: "heading-title text-stone-muted mb-1"),
                 tag.div(capture(&block))])
    end
  end

  # Eligibility sources labeled by kind (teams, granted positions, manual).
  def paperwork_sources(teams:, positions:, manual:)
    lines = []
    lines << paperwork_source_line("Teams", teams) if teams.any?
    lines << paperwork_source_line("Granted positions", positions) if positions.any?
    lines << paperwork_source_line("Manual", ["authorized manually"]) if manual

    return tag.div(value_or_dash(nil), class: "ms-4") if lines.empty?

    safe_join(lines)
  end

  def paperwork_source_line(label, titles)
    tag.div(safe_join([tag.div("#{label}:", class: "text-stone-muted font-semibold"), tag.div(titles.join(", "), class: "ms-4")]), class: "mb-2")
  end

  def paperwork_signups(signups)
    return tag.div(value_or_dash(nil), class: "ms-4") if signups.empty?

    safe_join(signups.map do |signup|
      text = if signup.begins.present?
               safe_join([signup.position_title, " ", datetime_format(signup.begins, tz: signup.timezone)])
             else
               signup.position_title
             end
      tag.div(text, class: "whitespace-nowrap")
    end)
  end
end
