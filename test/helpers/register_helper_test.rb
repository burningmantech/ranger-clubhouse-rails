# frozen_string_literal: true

require "test_helper"

class RegisterHelperTest < ActionView::TestCase
  include ApplicationHelper
  include RegisterHelper

  test "renders numbered chips with Registration progress aria label" do
    html = register_step_chips("intent")

    fragment = Nokogiri::HTML5.fragment(html)
    nav = fragment.at_css("nav")
    assert_equal "flex flex-row flex-wrap gap-2 my-4", nav["class"]
    assert_equal "Registration progress", nav["aria-label"]

    badges = nav.css("span.badge")
    assert_equal 3, badges.size
    assert_equal "1. Why are you here?", badges[0].text.strip
    assert_equal "step", badges[0]["aria-current"]
    assert_includes badges[0]["class"], "badge-primary"
    assert badges[0].at_css("i.fa-circle-dot")

    assert_equal "2. Before you register", badges[1].text.strip
    assert_nil badges[1]["aria-current"]
    assert_includes badges[1]["class"], "badge-secondary"
    assert_nil badges[1].at_css("i")

    assert_equal "3. Your details", badges[2].text.strip
    assert_includes badges[2]["class"], "badge-secondary"
  end

  test "marks finished steps with a check icon on later steps" do
    html = register_step_chips("form")
    badges = Nokogiri::HTML5.fragment(html).css("span.badge")

    assert badges[0].at_css("i.fa-check")
    assert badges[1].at_css("i.fa-check")
    assert_equal "step", badges[2]["aria-current"]
    assert badges[2].at_css("i.fa-circle-dot")
  end

  test "returns nil for closed and success steps" do
    assert_nil register_step_chips("closed")
    assert_nil register_step_chips("success")
  end
end
