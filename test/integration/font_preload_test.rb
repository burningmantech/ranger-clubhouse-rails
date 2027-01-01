# frozen_string_literal: true

require "test_helper"

# A preload the stylesheet does not ask for by the same URL downloads the font twice.
class FontPreloadTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper

  test "each preloaded font is the digested URL the stylesheet requests" do
    sign_in_as(person(:active_ranger))
    get me_root_url

    assert_response :success
    css = Rails.application.assets.load_path.find("tailwind.css").compiled_content
    hrefs = css_select("head link[rel=preload][as=font]").map { it["href"] }
    assert_equal 2, hrefs.size
    hrefs.each { |href| assert_includes css, "url(\"#{href}\")" }
  end
end
