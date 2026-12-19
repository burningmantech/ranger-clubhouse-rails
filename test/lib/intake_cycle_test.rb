# frozen_string_literal: true

require "test_helper"

class IntakeCycleTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers

  # [date, intake_year, open?, ended_notice?, last_attended_year]
  # Labor Day 2025 is September 1; Labor Day 2026 is September 7.
  DATE_CASES = [
    [Date.new(2026, 1, 1),  2026, false, false, 2025],
    [Date.new(2026, 2, 28), 2026, false, false, 2025],
    [Date.new(2026, 3, 1),  2026, true,  false, 2025],
    [Date.new(2026, 5, 15), 2026, true,  false, 2025],
    [Date.new(2026, 7, 1),  2026, true,  false, 2025],
    [Date.new(2026, 7, 2),  2027, false, true,  2025],
    [Date.new(2026, 9, 7),  2027, false, true,  2025], # Labor Day 2026
    [Date.new(2026, 9, 8),  2027, false, false, 2026], # Day after Labor Day 2026
    [Date.new(2026, 12, 31), 2027, false, false, 2026],
    [Date.new(2025, 9, 1),  2026, false, true,  2024], # Labor Day on Sept 1
    [Date.new(2025, 9, 2),  2026, false, false, 2025],
    [Date.new(2028, 2, 29), 2028, false, false, 2027]  # Leap day
  ].freeze

  teardown do
    Current.reset
    travel_back
  end

  test "cycle boundary constants are March 1 and July 1" do
    assert_equal [3, 1], IntakeCycle::START
    assert_equal [7, 1], IntakeCycle::LAST_DAY
  end

  test "answers year, open, ended notice, and attended years across the calendar" do
    DATE_CASES.each do |date, expected_year, expected_open, expected_notice, expected_last_year|
      label = date.iso8601
      assert_equal expected_year, IntakeCycle.year_for(date), "year_for(#{label})"
      assert_equal expected_open, IntakeCycle.open?(date), "open?(#{label})"
      assert_equal expected_notice, IntakeCycle.ended_notice?(date), "ended_notice?(#{label})"

      years = IntakeCycle.attended_years(date)
      assert_equal 1986, years.first, "attended_years(#{label}).first"
      assert_equal expected_last_year, years.last, "attended_years(#{label}).last"
      assert_equal (1986..expected_last_year).to_a, years, "attended_years(#{label})"
    end
  end

  test "gives the same answers under a Groundhog Day time" do
    DATE_CASES.each do |date, expected_year, expected_open, expected_notice, expected_last_year|
      Current.reset
      Current.groundhog_day_time = Time.zone.local(date.year, date.month, date.day, 15, 30, 0)
      assert_instance_of DateTime, Current.today

      label = "GHD #{date.iso8601}"
      [nil, Current.today, Current.time].each do |arg|
        args = arg.nil? ? [] : [arg]
        assert_equal expected_year, IntakeCycle.year_for(*args), "year_for #{label} (#{arg.class})"
        assert_equal expected_open, IntakeCycle.open?(*args), "open? #{label} (#{arg.class})"
        assert_equal expected_notice, IntakeCycle.ended_notice?(*args), "ended_notice? #{label} (#{arg.class})"
        assert_equal (1986..expected_last_year).to_a, IntakeCycle.attended_years(*args),
                     "attended_years #{label} (#{arg.class})"
      end
    end
  end
end
