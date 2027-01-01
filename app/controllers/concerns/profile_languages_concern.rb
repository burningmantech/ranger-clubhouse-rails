# frozen_string_literal: true

# The Known Languages actions shared by Me::LanguagesController and Person::LanguagesController.
# The including controller supplies `subject_person`, the path hooks and `can_edit_languages?`, and
# keeps its own gates and `before_action :set_language`, so the gates run before the row lookup.
module ProfileLanguagesConcern
  extend ActiveSupport::Concern

  included do
    helper_method :profile_index_path, :language_url, :language_edit_url, :language_new_url, :languages_index_url,
                  :can_edit_languages?
  end

  def index
    render template: "profile_languages/index", locals: { person: subject_person }
  end

  def new
    render template: "profile_languages/new",
           locals: { person: subject_person, language: PersonLanguage.new(proficiency: PersonLanguage::PROFICIENCY_UNKNOWN) }
  end

  def edit
    render template: "profile_languages/edit", locals: { person: subject_person, language: @language }
  end

  def create
    language = PersonLanguage.new(language_params)
    language.person_id = subject_person.id
    if language.save
      ui_flash_successful "Language", "created"
      redirect_to action: :index
    else
      render template: "profile_languages/new",
             locals: { person: subject_person, language: },
             status: :unprocessable_entity
    end
  end

  def update
    if @language.update(language_params)
      ui_flash_successful "Language", "updated"
      subject_person.person_language.reload
      redirect_to action: :index
    else
      ui_flash_submit_error
      render template: "profile_languages/edit",
             locals: { person: subject_person, language: @language },
             status: :unprocessable_entity
    end
  end

  def destroy
    @language.destroy
    ui_flash_successful "Language", "deleted"
    subject_person.person_language.reload
    redirect_to action: :index
  end

  private

  def language_params
    params.expect(person_language: [:language_name, :language_custom, :proficiency])
  end

  def set_language
    @language = subject_person.person_language.find(params.expect(:id))
  end
end
