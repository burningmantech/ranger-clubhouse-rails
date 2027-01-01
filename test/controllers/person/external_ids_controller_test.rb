# frozen_string_literal: true

require "test_helper"

class Person::ExternalIdsControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TimesheetAdminTestHelper

  setup do
    @target = person(:active_ranger)
    admin = person(:auditor_ranger)
    ensure_role(Role::ADMIN, "Admin")
    grant_role(admin, Role::ADMIN)
    sign_in_as(admin)
  end

  test "an update saves the IDs" do
    patch person_external_ids_path(@target), params: { person: { employee_id: "12345" } }

    assert_redirected_to person_external_ids_path(@target)
    assert_equal "12345", @target.reload.employee_id
  end

  # No field here has a rule a request can break, so the save is made to fail.
  # The refusal renders the page: its message belongs to that response only.
  test "a refused update shows its error once" do
    original = Person.method(:find_by)
    Person.define_singleton_method(:find_by) do |*args, **kwargs|
      original.call(*args, **kwargs).tap { |found| found&.define_singleton_method(:update_fields) { |_attributes| false } }
    end
    begin
      patch person_external_ids_path(@target), params: { person: { employee_id: "12345" } }
    ensure
      Person.singleton_class.remove_method(:find_by)
    end

    assert_response :unprocessable_entity
    assert_includes response.body, "Error updating the external IDs."

    get person_external_ids_path(@target)
    assert_not_includes response.body, "Error updating the external IDs."
  end
end
