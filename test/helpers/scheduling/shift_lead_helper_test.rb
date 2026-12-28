# frozen_string_literal: true

require "test_helper"

module Scheduling
  class ShiftLeadHelperTest < ActionView::TestCase
    test "the printed legend is cut to narrow columns while its titles still differ" do
      assert_not shift_lead_legend_wide?([["GerLd", "Gerlach Patrol Lead"], ["GPLdMn", "Gerlach Patrol Lead Mentee"]])
      assert_not shift_lead_legend_wide?([["NVOmgr", "Deputy Operations Manager"], ["Dirt", "Dirt"]])
      assert_not shift_lead_legend_wide?([])
    end

    test "titles the narrow columns cannot tell apart get the wide ones" do
      assert shift_lead_legend_wide?([["DOM", "Deputy Operations Manager"],
                                      ["NVOmgr", "Deputy Operations Manager (NVO)"]])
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
