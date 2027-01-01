# frozen_string_literal: true

class Me::LanguagesController < ApplicationController
  include ProfileLanguagesConcern

  layout "me"

  # Part of the profile, which past prospectives keep.
  skip_before_action :confine_past_prospective
  # The profile's own rule (Me::ProfileController#check_person_status).
  deny_status [Person::BONKED, Person::UBERBONKED], message: "Your status does not permit profile editing."

  before_action :set_language, only: [:edit, :update, :destroy]

  private

  def subject_person = current_user
  def profile_index_path = me_profile_path
  def language_url(language) = me_profile_language_path(language)
  def language_edit_url(language) = edit_me_profile_language_path(language)
  def language_new_url = new_me_profile_language_path
  def languages_index_url = me_profile_languages_path
  def can_edit_languages? = true
end
