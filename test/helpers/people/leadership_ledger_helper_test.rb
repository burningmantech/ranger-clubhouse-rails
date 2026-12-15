# frozen_string_literal: true

require "test_helper"

class People::LeadershipLedgerHelperTest < ActionView::TestCase
  include ActiveSupport::Testing::TimeHelpers
  include DateTimeHelper
  include IconHelper
  include ApplicationHelper
  include UiComponents::FilterBarHelper
  include People::LeadershipLedgerHelper

  test "leadership_season_range formats Nov 1 of the prior year through Oct 31 of the season year" do
    assert_equal "Nov 1, 2026 to Oct 31, 2027", leadership_season_range(2027)
    assert_equal "Nov 1, 1991 to Oct 31, 1992", leadership_season_range(1992)
  end

  test "leadership_tenure_cell renders aria-hidden short text with sr-only label, muted estimate with icon, or dash" do
    travel_to Time.zone.local(2026, 8, 15, 12, 0, 0) do
      known = LeadershipMember.new(
        join_date: Date.new(2019, 2, 3),
        start_date: Date.new(2025, 11, 1),
        end_date: Date.new(2026, 8, 15)
      )
      known_html = leadership_tenure_cell(known)
      assert_includes known_html, 'aria-hidden="true">7y 6m 12d</span>'
      assert_includes known_html, 'title="7 years, 6 months, 12 days"'
      assert_includes known_html, '<span class="sr-only">7 years, 6 months, 12 days</span>'
      assert_not_includes known_html, "aria-label"
      assert_not_includes known_html, "text-stone-muted"
      assert_not_includes known_html, "fa-circle-question"

      estimated = LeadershipMember.new(
        join_date: nil,
        start_date: Date.new(2025, 11, 1),
        end_date: nil
      )
      html = leadership_tenure_cell(estimated)
      assert_includes html, 'class="text-stone-muted"'
      assert_includes html, 'aria-hidden="true">10y 9m 14d</span>'
      assert_includes html, 'title="10 years, 9 months, 14 days"'
      assert_includes html, '<span class="sr-only">10 years, 9 months, 14 days</span>'
      assert_includes html, "fa-circle-question"
      assert_includes html, leadership_tenure_estimate_label(estimated)
      assert_includes html, "Nov 1, 2015"

      early_start = LeadershipMember.new(
        join_date: nil,
        start_date: Date.new(2012, 3, 1),
        end_date: nil
      )
      early_html = leadership_tenure_cell(early_start)
      assert_includes early_html, "Mar 1, 2012"

      historic = LeadershipMember.new(
        join_date: nil,
        start_date: nil,
        end_date: Date.new(2010, 10, 31)
      )
      assert_equal "—", leadership_tenure_cell(historic)
    end
  end

  test "leadership_end_date_cell renders current member, mid-season label, or plain date" do
    open_row = LeadershipMember.new(year: 2026, start_date: Date.new(2025, 11, 1), end_date: nil)
    assert_equal '<span class="text-stone-muted">current member</span>', leadership_end_date_cell(open_row)

    mid_season = LeadershipMember.new(year: 2026, start_date: Date.new(2025, 11, 1), end_date: Date.new(2026, 6, 14))
    mid_html = leadership_end_date_cell(mid_season)
    assert_includes mid_html, "2026-06-14"
    assert_includes mid_html, '<div class="text-stone-muted">left mid-cycle</div>'
    assert_not_includes mid_html, "<small"

    full_season = LeadershipMember.new(year: 2025, start_date: Date.new(2024, 11, 1), end_date: Date.new(2025, 10, 31))
    assert_equal "2025-10-31", leadership_end_date_cell(full_season)
  end

  test "leadership_name_filter_options puts All first followed by sorted deduplicated names" do
    fox = LeadershipMember.new(handle: "Fox")
    fox_lower = LeadershipMember.new(handle: "fox")
    dusty = LeadershipMember.new(handle: "Dusty")
    sections = [
      LeadershipLedger::Section.new(team: nil, team_name: "Alpha", everyone: [fox, dusty], members: [fox, dusty]),
      LeadershipLedger::Section.new(team: nil, team_name: "Beta", everyone: [fox_lower], members: [fox_lower])
    ]

    assert_equal [
      ["All", UiComponents::FilterBarHelper::ALL_FILTER],
      ["Dusty", "Dusty"],
      ["Fox", "Fox"]
    ], leadership_name_filter_options(sections)
  end
end
