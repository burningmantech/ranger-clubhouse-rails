# frozen_string_literal: true

require "test_helper"

class Vc::SpigotFlowReportHelperTest < ActionView::TestCase
  include Vc::SpigotFlowReportHelper

  # A cycle opens in July of the year before, so August comes round twice.
  test "a week outside the report's year says which year it is in" do
    assert_equal "Aug 9 – Aug 15", spigot_week_label(Date.new(2027, 8, 9), 2027)
    assert_equal "Aug 10 – Aug 16, 2026", spigot_week_label(Date.new(2026, 8, 10), 2027)
  end

  test "a count is shaded against the busiest week, and none is not shaded" do
    assert_nil spigot_shade(0, 0)
    assert_equal SPIGOT_SHADES, [1, 2, 5, 7, 10].map { |count| spigot_shade(count, 10) }
    assert_equal SPIGOT_SHADES.last, spigot_shade(1, 1)
  end
end
