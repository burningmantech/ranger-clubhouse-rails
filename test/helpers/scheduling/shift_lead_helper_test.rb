# frozen_string_literal: true

require "test_helper"

module Scheduling
  class ShiftLeadHelperTest < ActionView::TestCase
    test "the printed legend keeps enough of each title to tell it from the rest" do
      legend = [["GerLd", "Gerlach Patrol Lead"], ["GPLdMn", "Gerlach Patrol Lead Mentee"], ["Int", "Intercept"]]

      assert_equal 20, shift_lead_legend_chars(legend)
    end

    test "titles that differ early get the least the legend shows" do
      assert_equal 15, shift_lead_legend_chars([["NVOmgr", "Deputy Operations Manager"], ["RSL", "RSC Shift Lead"]])
    end

    test "short titles need no more than their own length" do
      assert_equal 9, shift_lead_legend_chars([["Int", "Intercept"], ["Dirt", "Dirt"]])
      assert_equal 0, shift_lead_legend_chars([["Dirt", "Dirt"]])
    end

    test "a shift of 6 to 6.5 hours is named for its part of the day" do
      { ["05:45", 6.5] => "Morning", ["11:45", 6.5] => "Afternoon", ["17:45", 6.5] => "Swing",
        ["23:45", 6.5] => "Graveyard", ["00:00", 6] => "Graveyard", ["06:00", 6] => "Morning",
        ["18:00", 6] => "Swing" }.each do |(begins, hours), period|
        assert_equal period, shift_lead_shift_period(shift_at(begins, hours)), "#{begins} for #{hours} hours"
      end
    end

    test "a shift of 8 to 8.5 hours has names of its own" do
      { ["07:45", 8.5] => "Day", ["15:45", 8.5] => "Evening", ["23:45", 8.5] => "Grave",
        ["08:00", 8] => "Day", ["16:00", 8] => "Evening", ["00:00", 8] => "Grave" }.each do |(begins, hours), period|
        assert_equal period, shift_lead_shift_period(shift_at(begins, hours)), "#{begins} for #{hours} hours"
      end
    end

    test "a shift of any other length, or one across two parts of the day, has no name" do
      [["11:45", 5.5], ["11:45", 7], ["07:45", 9], ["08:00", 6], ["06:10", 6.5], ["12:00", 8]].each do |begins, hours|
        assert_nil shift_lead_shift_period(shift_at(begins, hours)), "#{begins} for #{hours} hours"
      end
    end

    private

    def shift_at(begins, hours)
      begins = Time.zone.parse("2026-09-01 #{begins}")
      Slot::DirtTimeSlot.new(begins:, ends: begins + hours.hours, duration: hours.hours.to_i)
    end
  end
end
