# frozen_string_literal: true

require "test_helper"

# SurveyBuilder.record_answers, called without a request: the answers replace
# the person's old ones, per trainer where the group asks per trainer.
class SurveyBuilderTest < ActiveSupport::TestCase
  include SurveyTestHelper

  YEAR = 2025

  setup do
    setup_survey_positions
    @person = person(:echelon_ranger)
    @trainer = person(:active_ranger)
    @slot = Slot.create!(position_id: @dirt.id, begins: Time.zone.local(YEAR, 8, 20, 9),
                         ends: Time.zone.local(YEAR, 8, 20, 17), max: 10, description: "Session")
  end

  def rows(survey)
    SurveyAnswer.where(survey_id: survey.id).order(:survey_question_id)
                .pluck(:person_id, :survey_question_id, :response, :trainer_id, :slot_id, :can_share_name)
  end

  test "record_answers replaces the slot's answers, asking a trainer group per trainer" do
    survey = create_survey(position: @dirt, type: Survey::TRAINING, year: YEAR)
    venue = create_survey_question(survey, create_survey_group(survey))
    rating = create_survey_question(survey, create_survey_group(survey, title: "Trainers",
                                                                        type: SurveyGroup::TYPE_TRAINER))
    old = create_survey_answer(venue, person: @person, slot: @slot)

    SurveyBuilder.record_answers(survey, @person, @slot.id, [@trainer.id],
                                 { "question_#{venue.id}" => "Good room.", "question_#{rating.id}_#{@trainer.id}" => "6" })

    assert_not SurveyAnswer.exists?(old.id)
    assert_equal [[@person.id, venue.id, "Good room.", nil, @slot.id, true],
                  [@person.id, rating.id, "6", @trainer.id, @slot.id, true]], rows(survey)
  end

  test "record_answers keeps answers about a trainer the submission does not answer about" do
    survey = create_survey(position: @dirt, type: Survey::TRAINING, year: YEAR)
    venue = create_survey_question(survey, create_survey_group(survey))
    rating = create_survey_question(survey, create_survey_group(survey, title: "Trainers",
                                                                        type: SurveyGroup::TYPE_TRAINER))
    other = person(:auditor_ranger)
    responses = -> { SurveyAnswer.where(survey_id: survey.id).to_h { |a| [[a.survey_question_id, a.trainer_id], a.response] } }

    SurveyBuilder.record_answers(survey, @person, @slot.id, [@trainer.id],
                                 { "question_#{venue.id}" => "Good room.", "question_#{rating.id}_#{@trainer.id}" => "6" })
    SurveyBuilder.record_answers(survey, @person, @slot.id, [other.id],
                                 { "question_#{venue.id}" => "Still good.", "question_#{rating.id}_#{other.id}" => "5" })

    assert_equal({ [venue.id, nil] => "Still good.", [rating.id, @trainer.id] => "6", [rating.id, other.id] => "5" },
                 responses.call)
    assert_equal 3, SurveyAnswer.where(survey_id: survey.id).count

    # Answering about the first trainer again still replaces that trainer's answers.
    SurveyBuilder.record_answers(survey, @person, @slot.id, [@trainer.id],
                                 { "question_#{venue.id}" => "Fine.", "question_#{rating.id}_#{@trainer.id}" => "7" })

    assert_equal({ [venue.id, nil] => "Fine.", [rating.id, @trainer.id] => "7", [rating.id, other.id] => "5" },
                 responses.call)
    assert_equal 3, SurveyAnswer.where(survey_id: survey.id).count
  end

  test "record_answers shares a trainer's name in a trainer-on-trainer survey only when ticked" do
    survey = create_survey(position: @dirt, type: Survey::TRAINER, year: YEAR)
    question = create_survey_question(survey, create_survey_group(survey))

    SurveyBuilder.record_answers(survey, @person, @slot.id, [@trainer.id],
                                 { "question_#{question.id}_#{@trainer.id}" => "Steady." })

    assert_equal [[@person.id, question.id, "Steady.", @trainer.id, @slot.id, false]], rows(survey)
  end

  test "record_answers clears every earlier Alpha answer and skips a blank optional one" do
    survey = create_survey(position: @alpha, type: Survey::ALPHA, year: YEAR)
    question = create_survey_question(survey, create_survey_group(survey))
    old = create_survey_answer(question, person: @person)

    SurveyBuilder.record_answers(survey, @person, nil, [], { "question_#{question.id}" => "" })

    assert_not SurveyAnswer.exists?(old.id)
    assert_empty rows(survey)
  end

  test "record_answers keeps the old answers when a write fails" do
    survey = create_survey(position: @alpha, type: Survey::ALPHA, year: YEAR)
    question = create_survey_question(survey, create_survey_group(survey))
    old = create_survey_answer(question, person: @person)

    assert_raises(ActiveRecord::ActiveRecordError) do
      SurveyBuilder.record_answers(survey, @person, nil, [], { "question_#{question.id}" => "x" * 70_000 })
    end

    assert SurveyAnswer.exists?(old.id)
  end
end
