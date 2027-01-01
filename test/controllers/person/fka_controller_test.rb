# frozen_string_literal: true

require "test_helper"

class Person::FkaControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TimesheetAdminTestHelper
  include PersonTestFactory

  setup do
    @target = person(:active_ranger)
    @fka = @target.person_fka.create!(fka: "Oldname")
  end

  def sign_in_with(role, name)
    ensure_role(role, name)
    user = create_person("#{name}User")
    grant_role(user, role)
    sign_in_as(user)
  end

  test "a Mentor adds, edits and deletes an FKA" do
    sign_in_with(Role::MENTOR_INTERFACE, "Mentor")

    get new_person_fka_path(@target)
    assert_response :success

    assert_difference -> { @target.person_fka.count }, 1 do
      post person_fka_index_path(@target), params: { person_fka: { fka: "Newname" } }
    end
    assert_redirected_to edit_person_callsign_path(@target)

    get edit_person_fka_path(@target, @fka)
    assert_response :success

    patch person_fka_path(@target, @fka), params: { person_fka: { fka: "Renamed" } }
    assert_redirected_to edit_person_callsign_path(@target)
    assert_equal "Renamed", @fka.reload.fka

    assert_difference -> { @target.person_fka.count }, -1 do
      delete person_fka_path(@target, @fka)
    end
    assert_redirected_to edit_person_callsign_path(@target)
  end

  # Training Interface opens person pages but may not manage callsigns.
  test "a Training Interface user is refused every FKA action" do
    sign_in_with(Role::TRAINING_INTERFACE, "Trainer")

    assert_no_changes -> { @target.person_fka.order(:id).pluck(:id, :fka) } do
      get new_person_fka_path(@target)
      assert_redirected_to person_path(@target)

      post person_fka_index_path(@target), params: { person_fka: { fka: "Newname" } }
      assert_redirected_to person_path(@target)

      get edit_person_fka_path(@target, @fka)
      assert_redirected_to person_path(@target)

      patch person_fka_path(@target, @fka), params: { person_fka: { fka: "Renamed" } }
      assert_redirected_to person_path(@target)

      delete person_fka_path(@target, @fka)
      assert_redirected_to person_path(@target)
    end
    assert_equal "You are not authorized to manage callsigns.", flash[:error]
  end
end
