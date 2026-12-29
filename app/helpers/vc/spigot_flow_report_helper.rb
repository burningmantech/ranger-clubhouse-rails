# frozen_string_literal: true

module Vc::SpigotFlowReportHelper
  # The cell shading of Weekly Counts, lightest first. The darkest keeps the
  # count at 4.5:1 or better in both themes, so go no higher.
  SPIGOT_SHADES = %w[bg-primary/6 bg-primary/12 bg-primary/19 bg-primary/26 bg-primary/33].freeze

  # "Mar 2 – Mar 8", with the year when the week starts outside the report's: a
  # cycle opens in July of the year before.
  def spigot_week_label(monday, year)
    ending = monday.year == year ? DateTimeHelper::SHORT_MONTH_DAY : DateTimeHelper::DATE
    "#{monday.strftime(DateTimeHelper::SHORT_MONTH_DAY)} – #{(monday + 6).strftime(ending)}"
  end

  # A count's shade against the busiest week of its own milestone, nil for none.
  def spigot_shade(count, busiest)
    return if count.zero?

    SPIGOT_SHADES[[0.1, 0.25, 0.5, 0.75].count { |step| count.fdiv(busiest) > step }]
  end
end
