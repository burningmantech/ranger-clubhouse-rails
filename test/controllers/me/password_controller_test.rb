# frozen_string_literal: true

require "test_helper"

class Me::PasswordControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include CacheTestHelper

  setup do
    @person = person(:active_ranger)
    # Set a known password for testing
    @person.password = "password"
    @person.save!(validate: false)
    sign_in_as(@person)
  end

  # SEC-AUTHN-07: the current-password check is not a free guessing oracle.
  test "guessing the current password is limited per person" do
    with_cache_store do
      wrong = { password_form: { old_password: "wrong", password: "newpassword1", password_confirmation: "newpassword1" } }
      10.times { post me_profile_password_path, params: wrong }
      assert_response :unprocessable_entity

      post me_profile_password_path, params: wrong
      assert_redirected_to me_profile_edit_password_path
      assert_equal "Too many tries. Wait a minute, then try again.", flash[:error]
    end
  end

  # Edit action tests
  test "should get edit when authenticated" do
    get me_profile_edit_password_path
    assert_response :success
    assert_select "form"
    assert_select "input[name='password_form[old_password]']"
    assert_select "input[name='password_form[password]']"
    assert_select "input[name='password_form[password_confirmation]']"
  end

  test "should redirect to login when not authenticated" do
    sign_out
    get me_profile_edit_password_path
    assert_redirected_to root_path
  end

  # Update action - successful password change
  test "should update password with valid old password and new password" do
    post me_profile_password_path, params: {
      password_form: {
        old_password: "password",
        password: "newpassword123",
        password_confirmation: "newpassword123"
      }
    }

    assert_redirected_to me_profile_path
    assert_match(/password changed/i, flash[:notice])

    # Verify the password was actually changed
    @person.reload
    assert @person.authenticate("newpassword123"), "New password should work"
    assert_not @person.authenticate("password"), "Old password should not work"
  end

  test "a new password ends the person's other sign-ins and keeps this one" do
    elsewhere = @person.sessions.create!(session_id: "elsewhere-#{SecureRandom.hex(8)}", data: "")

    post me_profile_password_path, params: {
      password_form: { old_password: "password", password: "newpassword123", password_confirmation: "newpassword123" }
    }

    assert_not Session.exists?(elsewhere.id)
    assert Session.exists?(@test_session.id)
  end

  test "should update password with minimum length password" do
    post me_profile_password_path, params: {
      password_form: {
        old_password: "password",
        password: "12345678",
        password_confirmation: "12345678"
      }
    }

    assert_redirected_to me_profile_path

    @person.reload
    assert @person.authenticate("12345678"), "New 8-character password should work"
  end

  # Update action - incorrect old password
  test "should reject incorrect old password" do
    post me_profile_password_path, params: {
      password_form: {
        old_password: "wrongpassword",
        password: "newpassword123",
        password_confirmation: "newpassword123"
      }
    }

    assert_response :unprocessable_entity
    assert_select ".text-error", text: /incorrect/i

    # Verify password was not changed
    @person.reload
    assert @person.authenticate("password"), "Original password should still work"
  end

  # Update action - validation failures
  test "should reject missing old password" do
    post me_profile_password_path, params: {
      password_form: {
        old_password: "",
        password: "newpassword123",
        password_confirmation: "newpassword123"
      }
    }

    assert_response :unprocessable_entity
    assert_select ".text-error", text: /can't be blank/i
  end

  test "should reject missing new password" do
    post me_profile_password_path, params: {
      password_form: {
        old_password: "password",
        password: "",
        password_confirmation: ""
      }
    }

    assert_response :unprocessable_entity
    assert_select ".text-error", text: /can't be blank/i
  end

  test "should reject password shorter than 8 characters" do
    post me_profile_password_path, params: {
      password_form: {
        old_password: "password",
        password: "1234567",
        password_confirmation: "1234567"
      }
    }

    assert_response :unprocessable_entity
    assert_select ".text-error", text: /too short/i

    # Verify password was not changed
    @person.reload
    assert @person.authenticate("password"), "Original password should still work"
  end

  test "should reject password confirmation mismatch" do
    post me_profile_password_path, params: {
      password_form: {
        old_password: "password",
        password: "newpassword123",
        password_confirmation: "differentpassword"
      }
    }

    assert_response :unprocessable_entity
    assert_select ".text-error", text: /don't match/i

    # Verify password was not changed
    @person.reload
    assert @person.authenticate("password"), "Original password should still work"
  end

  test "should reject missing password confirmation" do
    post me_profile_password_path, params: {
      password_form: {
        old_password: "password",
        password: "newpassword123",
        password_confirmation: ""
      }
    }

    assert_response :unprocessable_entity
    assert_select ".text-error", text: /don't match/i
  end

  # Authentication requirement tests
  test "should redirect update to login when not authenticated" do
    sign_out
    post me_profile_password_path, params: {
      password_form: {
        old_password: "password",
        password: "newpassword123",
        password_confirmation: "newpassword123"
      }
    }

    assert_redirected_to root_path
  end

  # Edge case tests
  test "should handle multiple validation errors simultaneously" do
    post me_profile_password_path, params: {
      password_form: {
        old_password: "",
        password: "123",
        password_confirmation: "456"
      }
    }

    assert_response :unprocessable_entity
    # Should have multiple errors displayed
    assert_select ".text-error", minimum: 1
  end

  # SEC-AUTHN-09: sign-in strips what is typed, so the stored password is
  # stripped too; kept as typed, it could never sign in.
  test "should trim and validate password correctly" do
    post me_profile_password_path, params: {
      password_form: {
        old_password: "password",
        password: "  newpass1  ",
        password_confirmation: "  newpass1  "
      }
    }

    assert_redirected_to me_profile_path

    @person.reload
    assert @person.authenticate("newpass1"), "the password is stored without its surrounding spaces"
  end

  test "should handle special characters in password" do
    special_password = "P@ssw0rd!#$%"

    post me_profile_password_path, params: {
      password_form: {
        old_password: "password",
        password: special_password,
        password_confirmation: special_password
      }
    }

    assert_redirected_to me_profile_path

    @person.reload
    assert @person.authenticate(special_password), "Password with special characters should work"
  end

  test "should handle unicode characters in password" do
    unicode_password = "pässwörd123"

    post me_profile_password_path, params: {
      password_form: {
        old_password: "password",
        password: unicode_password,
        password_confirmation: unicode_password
      }
    }

    assert_redirected_to me_profile_path

    @person.reload
    assert @person.authenticate(unicode_password), "Password with unicode characters should work"
  end

  # Person#password= stores the password stripped, so the 8-character rule
  # judges the stripped value, and the current password is checked as sign-in
  # checks it.
  test "spaces around a password count for neither its length nor the current-password check" do
    post me_profile_password_path, params: {
      password_form: { old_password: "password ", password: "       x", password_confirmation: "       x" }
    }
    assert_response :unprocessable_entity
    assert @person.reload.authenticate("password"), "a one-character password was stored"

    post me_profile_password_path, params: {
      password_form: { old_password: " password ", password: " newpassword123", password_confirmation: " newpassword123" }
    }
    assert_redirected_to me_profile_path
    assert @person.reload.authenticate("newpassword123")
  end
end
