# frozen_string_literal: true

require "test_helper"

# What a submitted survey stores, one test per kind of group: a trainer-on-trainer
# survey (every group asked per trainer, the name shared only when ticked), a
# trainee survey's per-trainer group (the name always shared) and a standard group
# (no trainer).
class Me::SurveysWorkflowsTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include SurveyTestHelper

  YEAR = 2025

  setup do
    setup_survey_positions
    @session = Slot.create!(position_id: @dirt.id, begins: Time.zone.local(YEAR, 8, 20, 9),
                            ends: Time.zone.local(YEAR, 8, 20, 17), max: 10, description: "Session")
    trainer_slot = Slot.create!(position_id: positions(:training_lead).id, begins: @session.begins,
                                ends: @session.ends, max: 10, description: "Trainers")
    @trainer = person(:active_ranger)
    @other_trainer = person(:retired_ranger)
    @third_trainer = person(:alpha_ranger)
    [@trainer, @other_trainer, @third_trainer].each do |trainer|
      TrainerStatus.create!(person_id: trainer.id, slot_id: @session.id, trainer_slot_id: trainer_slot.id,
                            status: TrainerStatus::STATUS_ATTENDED)
      # SurveyBuilder.retrieve_slot_survey_trainers reads each trainer's photo, and fails without one.
      PersonPhoto.create!(person: trainer, status: PersonPhoto::APPROVED,
                          image_filename: "", orig_filename: "", profile_filename: "")
    end
  end

  def stored(question)
    SurveyAnswer.where(survey_question_id: question.id).order(:trainer_id)
                .pluck(:person_id, :response, :trainer_id, :slot_id, :can_share_name)
  end

  test "a trainer-on-trainer survey stores each answer per trainer with the name shared only when ticked" do
    survey = create_survey(position: @dirt, type: Survey::TRAINER, year: YEAR)
    question = create_survey_question(survey, create_survey_group(survey))
    skipped = create_survey_question(survey, question.survey_group, description: "Anything else?")
    sign_in_as(@trainer)

    post me_surveys_path(type: Survey::TRAINER, slot_id: @session.id),
         params: { survey: { "question_#{question.id}_#{@other_trainer.id}" => "Clear and kind.",
                             "share_name_#{@other_trainer.id}" => "1",
                             "question_#{question.id}_#{@third_trainer.id}" => "Well prepared." } }

    assert_redirected_to me_root_path
    assert_equal "Survey responses saved.", flash[:success], flash.to_h.inspect
    assert_equal [[@trainer.id, "Clear and kind.", @other_trainer.id, @session.id, true],
                  [@trainer.id, "Well prepared.", @third_trainer.id, @session.id, false]].sort_by { |row| row[2] },
                 stored(question)
    assert_empty stored(skipped)
  end

  test "a trainee survey stores a trainer group per trainer and a standard group once" do
    survey = create_survey(position: @dirt, type: Survey::TRAINING, year: YEAR)
    venue = create_survey_question(survey, create_survey_group(survey))
    rating = create_survey_question(survey, create_survey_group(survey, title: "Trainers",
                                                                        type: SurveyGroup::TYPE_TRAINER))
    trainee = person(:echelon_ranger)
    TraineeStatus.create!(person_id: trainee.id, slot_id: @session.id, status: TraineeStatus::STATUS_PASSED)
    sign_in_as(trainee)

    post me_surveys_path(type: Survey::TRAINING, slot_id: @session.id),
         params: { survey: { "question_#{venue.id}" => "Good room.",
                             "question_#{rating.id}_#{@trainer.id}" => "7",
                             "question_#{rating.id}_#{@other_trainer.id}" => "5",
                             "share_name_#{@trainer.id}" => "0" } }

    assert_redirected_to me_root_path
    assert_equal "Survey responses saved.", flash[:success], flash.to_h.inspect
    assert_equal [[trainee.id, "Good room.", nil, @session.id, true]], stored(venue)
    # The third trainer got no rating: a blank optional answer stores no row.
    assert_equal [[trainee.id, "7", @trainer.id, @session.id, true],
                  [trainee.id, "5", @other_trainer.id, @session.id, true]].sort_by { |row| row[2] },
                 stored(rating)
  end
end
