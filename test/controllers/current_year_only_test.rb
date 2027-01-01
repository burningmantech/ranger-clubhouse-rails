# frozen_string_literal: true

require "test_helper"

# The pages that always show the current year. Each one's own test shows it
# ignoring ?year=; this pins which pages they are, so adding or dropping the
# flag is a visible change.
class CurrentYearOnlyTest < ActiveSupport::TestCase
  PINNED = [
    Hq::AvailableSignUpsController, Hq::SchedulingController,
    Hq::TimesheetsController, Hq::MissingRequestsController,
    Mentoring::AlphaAcceptanceSheetsController, Mentoring::AlphaMentorAssignmentsController,
    Mentoring::AlphaSignoutController, Mentoring::AlphaStatusController,
    Mentoring::AlphasConvertController, Mentoring::ConvertProspectivesController,
    Mentoring::PotentialAlphasController
  ].freeze

  test "only the listed pages pin the current year" do
    Rails.application.eager_load!

    ApplicationController.descendants.each do |controller|
      assert_equal PINNED.include?(controller), controller.current_year_only, controller.name
    end
  end

  test "the flag is not an action" do
    PINNED.each do |controller|
      assert_empty controller.action_methods.to_a & %w[current_year_only current_year_only?], controller.name
    end
  end
end
