# frozen_string_literal: true

# Volunteer Coordinator administration of volunteer application questionnaire
# wording versions. Modeled on Vc::ReservedHandlesController.
class Vc::ProspectiveQuestionnairesController < ApplicationController
  layout "vc"

  authorize_role [Role::ADMIN, Role::VC_INTERFACE],
                 message: "Admin or Volunteer Coordinator role required to manage application questionnaires."

  before_action :set_questionnaire, only: %i[edit update destroy activate copy]

  def index
    @questionnaires = ProspectiveQuestionnaire
                        .includes(:created_by_person, :updated_by_person)
                        .order(active: :desc, updated_at: :desc, id: :desc)
                        .to_a
    @application_counts = ProspectiveApplication
                            .where(prospective_questionnaire_id: @questionnaires.map(&:id))
                            .group(:prospective_questionnaire_id)
                            .count
  end

  def new
    @questionnaire = ProspectiveQuestionnaire.new_from_active
  end

  def create
    @questionnaire = ProspectiveQuestionnaire.new(questionnaire_params)
    @questionnaire.active = !ProspectiveQuestionnaire.active.exists?
    @questionnaire.created_by_person = Current.person
    @questionnaire.updated_by_person = Current.person

    if @questionnaire.save
      redirect_to vc_prospective_questionnaires_path, success: "Version saved."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    @applications_count = @questionnaire.prospective_applications.count
    @locked = @applications_count.positive?
  end

  def update
    if @questionnaire.locked?
      redirect_to edit_vc_prospective_questionnaire_path(@questionnaire),
                  error: "This version is locked because applications have been submitted with it."
      return
    end

    @questionnaire.assign_attributes(questionnaire_params)
    @questionnaire.updated_by_person = Current.person if @questionnaire.changed?

    if @questionnaire.save
      redirect_to vc_prospective_questionnaires_path, success: "Version saved."
    else
      @applications_count = 0
      @locked = false
      render :edit, status: :unprocessable_entity
    end
  end

  def activate
    @questionnaire.activate!(person: Current.person)
    redirect_to vc_prospective_questionnaires_path, success: "Version activated.", status: :see_other
  end

  def copy
    copy = @questionnaire.duplicate!(person: Current.person)
    redirect_to edit_vc_prospective_questionnaire_path(copy),
                success: "Version copied. It stays inactive until you activate it.",
                status: :see_other
  end

  def destroy
    if @questionnaire.destroy
      redirect_to vc_prospective_questionnaires_path, success: "Version deleted.", status: :see_other
    else
      redirect_to vc_prospective_questionnaires_path,
                  error: @questionnaire.errors.full_messages.join(" "),
                  status: :see_other
    end
  end

  private

  def set_questionnaire
    @questionnaire = ProspectiveQuestionnaire.find(params[:id])
  end

  def questionnaire_params
    params.expect(prospective_questionnaire: [:title, *ProspectiveQuestionnaire::FORM_ATTRIBUTES])
  end
end
