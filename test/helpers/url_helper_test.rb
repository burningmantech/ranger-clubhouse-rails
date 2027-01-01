# frozen_string_literal: true

require "test_helper"

class UrlHelperTest < ActionView::TestCase
  include IconHelper

  # Two callers pass a Salesforce value as the title, so it is text, not markup.
  test "an external link escapes its title and keeps its icon" do
    html = ext_link("<b>Name</b>", "https://example.com/")

    assert_includes html, "&lt;b&gt;Name&lt;/b&gt;<i "
    assert_includes html, %(class="fa-solid fa-arrow-up-right-from-square)
    assert_includes html, %(target="_blank")
  end
end
