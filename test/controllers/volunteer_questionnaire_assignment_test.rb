# frozen_string_literal: true

require "test_helper"

# Verifies that a newly created web application on /volunteer records the
# questionnaire version that was active when it was created. Kept in its own
# file separate from test/controllers/volunteer_controller_test.rb.
class VolunteerQuestionnaireAssignmentTest < ActionDispatch::IntegrationTest
  include ActiveSupport::Testing::TimeHelpers

  setup do
    Rails.cache.clear
    Current.reset
    Setting.find_or_initialize_by(name: Setting::VOLUNTEER_APPLICATION_ENABLED).update!(value: "true")
  end

  teardown do
    travel_back
    Current.reset
    Rails.cache.clear
  end

  test "a new web application links to the currently active questionnaire version" do
    active = prospective_questionnaire(:active_default)

    travel_to Time.zone.local(2026, 5, 10, 12, 0, 0) do
      submit_web_application(email: "first.web.applicant@example.com")
    end

    created = ProspectiveApplication.find_by!(email: "first.web.applicant@example.com")
    assert_equal active, created.prospective_questionnaire
    assert_includes created.question_wording(:known_applicants).prompt, "2026"
  end

  test "after activating a second version, new web applications link to the new version while earlier ones keep theirs" do
    first_version = prospective_questionnaire(:active_default)
    second_version = prospective_questionnaire(:inactive_draft)

    travel_to Time.zone.local(2026, 5, 10, 12, 0, 0) do
      submit_web_application(email: "before.switch@example.com")

      second_version.activate!(person: person(:active_ranger))

      submit_web_application(email: "after.switch@example.com")
    end

    earlier = ProspectiveApplication.find_by!(email: "before.switch@example.com")
    later = ProspectiveApplication.find_by!(email: "after.switch@example.com")

    assert_equal first_version, earlier.prospective_questionnaire
    assert_equal second_version, later.prospective_questionnaire
    assert_equal "Who else do you know applying for 2026?", later.question_wording(:known_applicants).prompt
  end

  private

  def submit_web_application(email:)
    post volunteer_path(step: "reason"),
         params: { volunteer_vetting_form: { reason: VolunteerVettingForm::REASON_BECOME_RANGER } }
    post volunteer_path(step: "age"), params: { volunteer_vetting_form: { over_18: "yes" } }
    post volunteer_path(step: "attended"), params: { volunteer_vetting_form: { attended: "yes" } }
    post volunteer_path(step: "years"), params: { volunteer_vetting_form: { years: ["", "2024"] } }
    post volunteer_path(step: "email"),
         params: { volunteer_email_form: { email:, human_answer: RegisterForm::HUMAN_ANSWER.to_s } }
    post volunteer_path(step: "email_confirm")
  end
end
