# frozen_string_literal: true

require "test_helper"

# Pins the role gate PersonConcern applies to every /person/:id page.
#
# Shift Management is admitted so HQ Window workers can follow the HQ sidebar
# link-outs. That grant is deliberately app-wide across PersonConcern, so these
# tests also pin its boundary: the pages that layer their own authorize_role or
# authorize_ability on top stay closed to Shift Management alone.
class PersonConcernTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TimesheetAdminTestHelper

  setup do
    Rails.cache.clear

    @target = person(:active_ranger)
    @viewer = person(:auditor_ranger)

    ensure_role(Role::SHIFT_MANAGEMENT, "Shift Management")
    grant_role(@viewer, Role::SHIFT_MANAGEMENT)
  end

  teardown do
    Rails.cache.clear
  end

  test "shift management alone opens a PersonConcern page" do
    sign_in_as(@viewer)

    get person_scheduling_path(@target, year: Current.year)

    assert_response :success
  end

  # PersonTimesheetConcern declares its own authorize_role, and authorize_role
  # is last-call-wins — so it replaces the PersonConcern list rather than
  # extending it, and Shift Management does not reach the timesheet page.
  test "shift management alone does not open the timesheet page" do
    sign_in_as(@viewer)

    get person_timesheets_path(@target, year: Current.year)

    assert_redirected_to me_root_path
  end

  test "a person with none of the gate roles is still refused" do
    stranger = person(:ranger_with_custom_gender)
    sign_in_as(stranger)

    get person_scheduling_path(@target, year: Current.year)

    assert_redirected_to me_root_path
  end

  test "a seasonal trainer opens the overview, with no way on to the pages under it" do
    sign_in_seasonal_trainer

    get person_path(@target)

    assert_response :success
    assert_select "a[href=?]", person_path(@target), text: /Overview/
    links = css_select("a[href^='#{person_path(@target)}/']").pluck("href").uniq
    assert_equal [person_redirect_to_hq_path(@target)], links
  end

  # Read off the routes, so a person page added later is covered too.
  test "a seasonal trainer opens no page under the overview" do
    sign_in_seasonal_trainer
    routes = Rails.application.routes.routes.select do |route|
      route.defaults[:controller]&.start_with?("person/") && route.verb == "GET" && route.required_parts == [:person_id]
    end
    paths = routes.map { |route| route.format(person_id: @target.id, format: route.requirements[:format]) }

    assert_includes paths, person_training_path(@target)
    paths.each do |path|
      get path
      assert_redirected_to me_root_path, "#{path} opened"
    end
  end

  test "a seasonal trainer changes nothing under the overview" do
    sign_in_seasonal_trainer

    assert_no_difference -> { PersonOnlineCourse.count } do
      post person_training_mark_completed_path(@target, year: Current.year)
    end
    assert_redirected_to me_root_path
  end

  test "a seasonal trainer granted another person-page role keeps the pages it opens" do
    [Role::TRAINING_INTERFACE, Role::SHIFT_MANAGEMENT].zip([:echelon_ranger, :retired_ranger]) do |role_id, name|
      viewer = person(name)
      grant_seasonal_trainer(viewer)
      grant_role(viewer, role_id)
      reset!
      sign_in_as(viewer)

      get person_scheduling_path(@target, year: Current.year)

      assert_response :success
    end
  end

  private

  def sign_in_seasonal_trainer
    viewer = person(:ranger_with_custom_gender)
    grant_seasonal_trainer(viewer)
    sign_in_as(viewer)
  end
end
