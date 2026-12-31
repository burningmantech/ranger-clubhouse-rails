# frozen_string_literal: true

require "test_helper"

class Person::StatusesControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TimesheetAdminTestHelper

  setup do
    Rails.cache.clear
    @admin = person(:auditor_ranger)
    @vc = person(:echelon_ranger)
    @target = person(:active_ranger)

    ensure_role(Role::ADMIN, "Admin")
    ensure_role(Role::VC_INTERFACE, "Volunteer Coordinator")
    grant_role(@admin, Role::ADMIN)
    grant_role(@vc, Role::VC_INTERFACE)
    sign_in_as(@vc)
  end

  test "a Volunteer Coordinator changes a Ranger's status" do
    patch person_status_path(@target), params: { person: { status: Person::INACTIVE } }

    assert_redirected_to person_path(@target)
    assert_equal Person::INACTIVE, @target.reload.status
  end

  # A status such as resigned strips every permission the person holds.
  test "only an Admin changes the status of an Admin" do
    status = @admin.status

    patch person_status_path(@admin), params: { person: { status: Person::RESIGNED } }

    assert_redirected_to person_path(@admin)
    assert_equal "You are not authorized to manage the status.", flash[:error]
    assert_equal status, @admin.reload.status
  end
end
