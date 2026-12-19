# frozen_string_literal: true

require "test_helper"

class VolunteerHelperTest < ActionView::TestCase
  include ApplicationHelper
  include DateTimeHelper
  include VolunteerHelper

  test "renders the three volunteer application parts with Check You Qualify active in Part 1" do
    html = volunteer_step_chips("reason")

    fragment = Nokogiri::HTML5.fragment(html)
    nav = fragment.at_css("nav")
    assert_equal "Application progress", nav["aria-label"]

    badges = nav.css("span.badge")
    assert_equal ["1. Check You Qualify", "2. Confirm Email", "3. Your Application"],
                 badges.map { |badge| badge.text.strip }
    assert_equal "step", badges[0]["aria-current"]
    assert badges[0].at_css("i.fa-circle-dot")
    assert_nil badges[1]["aria-current"]
    assert_nil badges[2]["aria-current"]
  end

  test "marks Check You Qualify done and Confirm Email current across Part 2 steps" do
    %w[
      email email_ranger email_applicant email_account_continue email_account_exists
      email_verify_waiting email_application_on_file email_application_closed email_link_sent
      email_confirm check_inbox confirm confirm_invalid
    ].each do |step|
      html = volunteer_step_chips(step)
      badges = Nokogiri::HTML5.fragment(html).css("span.badge")

      assert badges[0].at_css("i.fa-check"), "expected Part 1 checked on #{step}"
      assert_equal "step", badges[1]["aria-current"], "expected Part 2 current on #{step}"
      assert badges[1].at_css("i.fa-circle-dot"), "expected Part 2 dot on #{step}"
      assert_nil badges[2].at_css("i"), "expected Part 3 inactive on #{step}"
    end
  end

  test "marks Parts 1 and 2 done and Your Application current on the application step" do
    html = volunteer_step_chips("application")
    badges = Nokogiri::HTML5.fragment(html).css("span.badge")

    assert badges[0].at_css("i.fa-check")
    assert badges[1].at_css("i.fa-check")
    assert_equal "step", badges[2]["aria-current"]
    assert badges[2].at_css("i.fa-circle-dot")
  end

  test "returns nil on closed, not_found, and rate_limited steps" do
    %w[closed not_found rate_limited].each do |step|
      assert_nil volunteer_step_chips(step), "expected nil chips on #{step}"
    end
  end

  test "volunteer_application_status_message uses neutral wording for bonked statuses" do
    [ProspectiveApplication::STATUS_REJECT_PRE_BONK, ProspectiveApplication::STATUS_REJECT_UBERBONKED].each do |status|
      app = ProspectiveApplication.new(status:, year: 2026)
      message = volunteer_application_status_message(app)

      assert_includes message, "on file"
      assert_no_match(/bonk|reject/i, message)
    end
  end

  test "volunteer_application_status_message uses apologetic wording for rejected statuses and tells created accounts to sign in" do
    [
      ProspectiveApplication::STATUS_REJECT_TOO_YOUNG,
      ProspectiveApplication::STATUS_REJECT_UNQUALIFIED,
      ProspectiveApplication::STATUS_REJECT_REGIONAL,
      ProspectiveApplication::STATUS_REJECT_RETURNING_RANGER
    ].each do |status|
      message = volunteer_application_status_message(ProspectiveApplication.new(status:, year: 2026))
      assert_match(/We are sorry/i, message)
      assert_match(/apply again once you meet the qualifications/i, message)
    end

    duplicate_message = volunteer_application_status_message(
      ProspectiveApplication.new(status: ProspectiveApplication::STATUS_DUPLICATE, year: 2026)
    )
    assert_match(/We are sorry/i, duplicate_message)
    assert_no_match(/duplicate/i, duplicate_message)

    created_message = volunteer_application_status_message(
      ProspectiveApplication.new(status: ProspectiveApplication::STATUS_CREATED, year: 2026)
    )
    assert_match(/Sign in to the Clubhouse/i, created_message)
  end

  test "volunteer_question_prompt renders questionnaire prompt and returns nil when blank" do
    wording = ProspectiveQuestionnaire::QuestionWording.new(
      prompt: ERB::Util.html_escape("Why do you wish to become a Ranger?"),
      help_text: "".html_safe
    )
    html = volunteer_question_prompt(wording)
    fragment = Nokogiri::HTML5.fragment(html)
    assert_equal "Why do you wish to become a Ranger?", fragment.at_css("p").text

    assert_nil volunteer_question_prompt(nil)
    blank_wording = ProspectiveQuestionnaire::QuestionWording.new(prompt: "".html_safe, help_text: "".html_safe)
    assert_nil volunteer_question_prompt(blank_wording)
  end

  test "volunteer_review_start_date formats IntakeCycle::START for the given year" do
    assert_equal "March 1, 2027", volunteer_review_start_date(2027)
  end

  test "volunteer_multiline_text escapes HTML, preserves line breaks, and uses value_or_dash when blank" do
    html = volunteer_multiline_text("<b>Hello</b>\nSecond line")
    assert_equal "&lt;b&gt;Hello&lt;/b&gt;<br>Second line", html
    assert html.html_safe?
    assert_equal "\u2014", volunteer_multiline_text("")
  end

  test "volunteer_state_options and label follow CountryStateHelper for US, CA, AU and non-state countries" do
    assert_equal "State", volunteer_state_label("US")
    assert_equal "Province", volunteer_state_label("CA")
    assert_equal "State/Territory", volunteer_state_label("AU")
    assert_equal "State / Province", volunteer_state_label("GB")

    assert_equal ["\u2014", ""], volunteer_state_options("US").first
    assert_includes volunteer_state_options("US"), ["Nevada", "NV"]
    assert_empty volunteer_state_options("GB")
  end

  test "volunteer_events_attended_text and volunteer_mailing_address_lines format answers cleanly" do
    app = ProspectiveApplication.new(
      events_attended: "2019;2024;2025",
      street: "123 Playa Way",
      city: "Reno",
      state: "NV",
      postal_code: "89501",
      country: "US"
    )
    assert_equal "2025, 2024, 2019", volunteer_events_attended_text(app)
    assert_equal ["123 Playa Way", "Reno, NV 89501", "United States"], volunteer_mailing_address_lines(app)

    uk_app = ProspectiveApplication.new(
      events_attended: "",
      street: "10 Downing Street",
      city: "London",
      state: "",
      postal_code: "SW1A 2AA",
      country: "GB"
    )
    assert_equal "\u2014", volunteer_events_attended_text(uk_app)
    assert_equal ["10 Downing Street", "London SW1A 2AA", "United Kingdom"], volunteer_mailing_address_lines(uk_app)
  end
end
