# frozen_string_literal: true

require "test_helper"

# The helpers ApplicationController includes for its views are private, so no
# controller inherits one as an action: only its own routed actions remain.
class ApplicationControllerActionMethodsTest < ActiveSupport::TestCase
  # AuthenticationTestHelper prepends its own public sign-in seam in the test
  # run only; production has none of it.
  TEST_SUPPORT = %w[find_session_by_cookie test_session test_session=].freeze

  test "no action is inherited from ApplicationController" do
    assert_empty ApplicationController.action_methods.to_a - TEST_SUPPORT
    assert_equal %w[index show], (Admin::ActionLogsController.action_methods.to_a - TEST_SUPPORT).sort
  end

  # The views' route seams, accessors and page config are not actions either.
  test "controller seams and accessors are not action methods" do
    {
      Me::LanguagesController => %w[profile_index_path language_url can_edit_languages?],
      Person::LanguagesController => %w[profile_index_path language_url can_edit_languages?],
      Me::PhotosController => %w[profile_index_path profile_photo_path profile_index_label crop_cancel_deletes?],
      Person::PhotosController => %w[profile_index_path profile_photo_path],
      Vc::PhotosReviewController => %w[profile_index_path profile_index_label crop_cancel_deletes?],
      Me::ProfileController => %w[is_me is_me=],
      Person::ProfilesController => %w[is_me is_me=],
      Agreements::BulkSignatureController => %w[bulk_page_config bulk_page_config= bulk_page_config?]
    }.each do |controller, seams|
      assert_empty controller.action_methods.to_a & seams, controller.name
    end
    assert Agreements::BulkSignatureController.bulk_page_config.key?(:title)
  end
end
