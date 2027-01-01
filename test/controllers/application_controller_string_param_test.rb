# frozen_string_literal: true

require "test_helper"

# ApplicationController#string_param: the one optional top-level value a page
# reads, trimmed, and nil for anything that is not a non-blank String.
class ApplicationControllerStringParamTest < ActiveSupport::TestCase
  test "a string is trimmed, and a blank, missing, array or hash value reads as nil" do
    controller = ApplicationController.new
    controller.params = ActionController::Parameters.new(
      text: "  Hubcap ", blank: "   ", list: ["x"], hash: { "a" => "b" }
    )

    assert_equal "Hubcap", controller.send(:string_param, :text)
    assert_nil controller.send(:string_param, :blank)
    assert_nil controller.send(:string_param, :missing)
    assert_nil controller.send(:string_param, :list)
    assert_nil controller.send(:string_param, :hash)
  end
end
