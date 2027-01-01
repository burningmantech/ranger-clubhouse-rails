# frozen_string_literal: true

class Person::LanguagesController < ApplicationController
  layout "person"

  include PersonConcern
  include ProfileLanguagesConcern

  authorize_role [Role::ADMIN, Role::VC_INTERFACE, Role::EVENT_MANAGEMENT, Role::EVENT_MANAGEMENT_ON_PLAYA]

  before_action :require_edit_permission, only: %i[new create edit update destroy]
  before_action :set_language, only: %i[edit update destroy]

  private

  def subject_person = @person
  def profile_index_path = person_profile_path(@person)
  def language_url(language) = person_profile_language_path(@person, language)
  def language_edit_url(language) = edit_person_profile_language_path(@person, language)
  def language_new_url = new_person_profile_language_path(@person)
  def languages_index_url = person_profile_languages_path(@person)
  def can_edit_languages? = has_role?([Role::ADMIN, Role::VC_INTERFACE])

  def require_edit_permission
    return true if can_edit_languages?
    redirect_to person_profile_path(@person), alert: "You are not permitted to edit languages for this person."
    false
  end
end
