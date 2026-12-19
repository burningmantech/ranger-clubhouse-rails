# frozen_string_literal: true

require "application_system_test_case"

# Walks the entire public volunteer application flow in a real browser:
# start page, vetting questions, email confirmation, five application
# questions, submission, Application Received, and editing an answer.
class VolunteerApplicationTest < ApplicationSystemTestCase
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  setup do
    Rails.cache.clear
    Current.reset
    Setting.find_or_initialize_by(name: Setting::VOLUNTEER_APPLICATION_ENABLED).update!(value: "true")
    ActionMailer::Base.deliveries.clear
    clear_enqueued_jobs
  end

  teardown do
    travel_back
    Current.reset
    Rails.cache.clear
    ActionMailer::Base.deliveries.clear
    clear_enqueued_jobs
  end

  test "applicant completes the full public volunteer application and edits an answer on Application Received" do
    travel_to Time.zone.local(2026, 5, 15, 12, 0, 0) do
      # Start page
      visit volunteer_path
      assert_selector "h1", text: "Volunteer Application"
      assert_section_visible "Before You Begin"
      click_link "Start Application"

      # Part 1: Check You Qualify
      assert_section_visible "Your Reason for Applying"
      choose "I want to become a Black Rock Ranger"
      click_button "Continue"

      assert_section_visible "Age Requirement"
      choose "Yes, I will be 18 or older"
      click_button "Continue"

      assert_section_visible "Burning Man Attendance"
      choose "Yes, I have attended Burning Man at least once from 2016 to 2025"
      click_button "Continue"

      assert_section_visible "Years Attended"
      check "2024"
      click_button "Continue"

      # Part 2: Confirm Email
      assert_section_visible "Confirm Your Email"
      fill_in "Email Address", with: "system.applicant@example.com"
      fill_in RegisterForm::HUMAN_QUESTION, with: RegisterForm::HUMAN_ANSWER.to_s
      click_button "Continue"

      assert_section_visible "Check Your Email Address"
      assert_text "system.applicant@example.com"
      perform_enqueued_jobs do
        click_button "Yes, Send Confirmation Email"
        assert_section_visible "Check Your Inbox"
      end

      verify_mail = ActionMailer::Base.deliveries.find { |mail| mail.to == ["system.applicant@example.com"] }
      assert_not_nil verify_mail, "expected verification email to be delivered"
      confirm_path = verify_mail.text_part.body.to_s[%r{/volunteer/confirm/\S+}]
      assert_not_nil confirm_path, "expected confirm link in verification email"

      # Confirm email address
      visit confirm_path
      assert_section_visible "Confirm Your Email"
      click_button "Confirm My Email Address"

      # Part 3: Five questions
      assert_section_visible "Why Become a Ranger"
      assert_text "Question 1 of 5"
      fill_in "Your Answer", with: "I want to help keep Black Rock City safe.\nCommunity support matters to me."
      click_button "Save and Continue"

      assert_section_visible "Callsigns"
      assert_text "Question 2 of 5"
      fill_in "Callsign 1", with: "DustyFox"
      fill_in "Callsign 2", with: "PlayaOwl"
      fill_in "Callsign 3", with: "Starlight"
      fill_in "Callsign 4", with: "Sunburst"
      fill_in "Callsign 5", with: "Compass"
      click_button "Save and Continue"

      assert_section_visible "Rangers You Know"
      assert_text "Question 3 of 5"
      fill_in "Rangers You Know (optional)", with: "Firecracker, Moonbeam"
      click_button "Save and Continue"

      assert_section_visible "Other Applicants You Know"
      assert_text "Question 4 of 5"
      # Leave optional question blank to verify "—" display on Application Received.
      click_button "Save and Continue"

      assert_section_visible "Contact Details"
      assert_text "Question 5 of 5"
      wait_for_controller("country-state", "form[data-controller~='country-state']")

      fill_in "Legal First Name", with: "Maya"
      fill_in "Legal Last Name", with: "Sandstorm"
      fill_in "Street Address", with: "123 Playa Way"
      fill_in "City", with: "Reno"
      fill_in "Postal Code", with: "89501"
      fill_in "Phone", with: "(775) 555-0199"
      select "United States", from: "Country"
      assert_selector "select#volunteer_application_form_state option", minimum: 2
      select "Nevada", from: "State"
      assert_equal "NV", find("#volunteer_application_form_state").value
      click_button "Submit Application"

      # Application Received
      assert_section_visible "Application Received"
      assert_text "Your application for the 2026 Burning Man event has been received."
      assert_text "The Volunteer Coordinators will be in touch by email."
      assert_text "2024"
      assert_text "I want to help keep Black Rock City safe."
      assert_text "Community support matters to me."
      assert_text "DustyFox"
      assert_text "Firecracker, Moonbeam"
      assert_text "Maya Sandstorm"
      assert_text "123 Playa Way"
      assert_text "Reno, NV 89501"
      assert_text "United States"
      assert_text "(775) 555-0199"

      within_section "Other Applicants You Know" do
        assert_text "\u2014"
      end

      # Edit Years Attended from Application Received and return
      within_section "Years Attended" do
        click_link "Edit"
      end
      assert_section_visible "Years Attended"
      assert_button "Save and Return"
      assert_link "Back to Application Received"
      # The link shares this page's path: active-links must not mark it current.
      assert_no_selector "a.active", text: "Back to Application Received"
      check "2025"
      click_button "Save and Return"

      assert_section_visible "Application Received"
      assert_text "Answer saved."
      within_section "Years Attended" do
        assert_text "2025, 2024"
      end

      application = ProspectiveApplication.find_by!(email: "system.applicant@example.com")
      assert_equal ProspectiveApplication::STATUS_PENDING, application.status
      assert_equal 2026, application.year
      assert_equal "2024;2025", application.events_attended
      assert_equal ProspectiveApplication::EXPERIENCE_BRC2, application.experience
      assert_equal "+17755550199", application.phone
    end
  end
end
