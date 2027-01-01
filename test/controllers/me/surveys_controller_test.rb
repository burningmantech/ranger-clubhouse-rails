# frozen_string_literal: true

require "test_helper"

# Submitting a survey from /me: the answers replace the person's old ones, and a
# request that does not carry a set of answers, or fails to save, changes nothing.
class Me::SurveysControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include SurveyTestHelper

  YEAR = 2025

  setup do
    setup_survey_positions
    @alpha_person = person(:alpha_ranger)
    Timesheet.create!(person_id: @alpha_person.id, position_id: Position::ALPHA,
                      on_duty: Time.zone.local(YEAR, 8, 25, 9), off_duty: Time.zone.local(YEAR, 8, 25, 17),
                      additional_notes: "Alpha shift")

    @survey = create_survey(position: @alpha, type: Survey::ALPHA, year: YEAR)
    @question = create_survey_question(@survey, create_survey_group(@survey))
    @old_answer = create_survey_answer(@question, person: @alpha_person)

    sign_in_as(@alpha_person)
  end

  test "submitting the survey replaces the old answers" do
    post me_surveys_path(type: Survey::ALPHA, year: YEAR),
         params: { survey: { "question_#{@question.id}" => "Loved it." } }

    assert_redirected_to me_root_path
    assert_equal "Survey responses saved.", flash[:success]
    assert_not SurveyAnswer.exists?(@old_answer.id)
    assert_equal "Loved it.", SurveyAnswer.find_by(survey_question_id: @question.id, person_id: @alpha_person.id).response
  end

  test "a survey scope that is not a set of answers is refused before the old answers are cleared" do
    post me_surveys_path(type: Survey::ALPHA, year: YEAR), params: { survey: "x" }

    assert_redirected_to me_root_path
    assert_equal "An error occurred while saving your responses. Please try again.", flash[:error]
    assert SurveyAnswer.exists?(@old_answer.id)
  end

  test "a required question left blank is named in the summary above the form and nothing is saved" do
    required = create_survey_question(@survey, @question.survey_group, description: "What would you change?",
                                                                       is_required: true)

    post me_surveys_path(type: Survey::ALPHA, year: YEAR),
         params: { survey: { "question_#{@question.id}" => "Loved it." } }

    assert_response :unprocessable_content
    assert_nil flash[:error]
    assert_select "#form-error-summary li", text: %(A response is required for "What would you change?".)
    assert SurveyAnswer.exists?(@old_answer.id)
    assert_not SurveyAnswer.exists?(survey_question_id: required.id)
    assert_equal 1, SurveyAnswer.where(person_id: @alpha_person.id).count
  end

  test "an answer too long to save keeps the old answers" do
    post me_surveys_path(type: Survey::ALPHA, year: YEAR),
         params: { survey: { "question_#{@question.id}" => "x" * 70_000 } }

    assert_redirected_to me_root_path
    assert_equal "An error occurred while saving your responses. Please try again.", flash[:error]
    assert SurveyAnswer.exists?(@old_answer.id)
  end

  # A mentoring survey names the people on duty in the other position, so only
  # someone who worked the session may open or answer it.
  test "a mentoring survey is refused to someone who did not work the session" do
    survey = create_survey(position: @gd_mentee, type: Survey::MENTEES_FOR_MENTOR, year: YEAR,
                           mentoring_position: @gd_mentor)
    question = create_survey_question(survey, create_survey_group(survey))
    slot = mentee_shift(Time.zone.local(YEAR, 8, 26, 9))
    mentor_entry(person(:active_ranger), slot.begins, off_duty: slot.ends)
    mentee = person(:echelon_ranger)
    mentee_entry(mentee, slot.begins, off_duty: slot.ends, slot:)

    get me_surveys_path(type: Survey::MENTEES_FOR_MENTOR, slot_id: slot.id)

    assert_redirected_to me_root_path
    assert_equal "You are not marked as having worked the mentoring session.", flash[:error]

    post me_surveys_path(type: Survey::MENTEES_FOR_MENTOR, slot_id: slot.id),
         params: { survey: { "question_#{question.id}" => "Great mentor." } }

    assert_redirected_to me_root_path
    assert_equal "You are not marked as having worked the mentoring session.", flash[:error]
    assert_not SurveyAnswer.exists?(survey_id: survey.id)

    sign_in_as(mentee)
    get me_surveys_path(type: Survey::MENTEES_FOR_MENTOR, slot_id: slot.id)

    assert_response :success
  end

  # lexxy-content is what gives a saved list its markers and a table its borders.
  # The management page's preview has it, so without it here the people
  # answering saw something the person who wrote the survey never did.
  test "the prologue and the epilogue are shown in the container saved text is styled by" do
    @survey.update!(prologue: "<ul><li>Read this first</li></ul>",
                    epilogue: "<figure><table><tbody><tr><td>Thank you</td></tr></tbody></table></figure>")

    get me_surveys_path(type: Survey::ALPHA, year: YEAR)

    assert_response :success
    assert_select "[role=alert] .lexxy-content li", text: "Read this first"
    assert_select ".lexxy-content table td", text: "Thank you"
  end
end
