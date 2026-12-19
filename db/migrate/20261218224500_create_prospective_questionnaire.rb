# frozen_string_literal: true

# Versioned wording (a prompt and a help text) for each of the five fixed
# volunteer application questions. One version is active at a time, and each
# web application records which version was active when it was created.
#
# The initial active version is seeded by plain insert through a migration-local
# model so no ActionLog audit row is written when nobody is signed in.
class CreateProspectiveQuestionnaire < ActiveRecord::Migration[8.1]
  INITIAL_TITLE = "Default Volunteer Application"

  INITIAL_CONTENT = {
    "why_volunteer" => {
      "prompt" => "Why do you wish to become a Ranger?",
      "help_text" => "Please provide at least one to two sentences (minimum 20 characters)."
    },
    "handles" => {
      "prompt" => "Provide five callsigns for your possible Ranger handle.",
      "help_text" => "Rangers frequently deal with delicate and sensitive situations, so please avoid sexually " \
                     "suggestive or offensive callsigns. Enter only the handle itself without explanations. Each " \
                     "handle must contain at least four letters or numbers, must not include the word \"Ranger\", " \
                     "and all five must be unique."
    },
    "known_rangers" => {
      "prompt" => "What Burning Man Rangers do you know, if any?",
      "help_text" => "List their Ranger handles separated by commas. You may leave this blank if you do not know any Rangers."
    },
    "known_applicants" => {
      "prompt" => "Do you know anyone else applying to the Rangers for the {{year}} application year, if any?",
      "help_text" => "List their names separated by commas. You may leave this blank if you do not know any other applicants."
    },
    "contact_details" => {
      "prompt" => "Provide your legal first and last name, mailing address, and phone number.",
      "help_text" => "All fields are required. Your legal name and contact information are used for ticketing, " \
                     "mailings, and account setup."
    }
  }.freeze

  # Seeding through the live model would tie this migration to future
  # validations and write an ActionLog row with nobody signed in.
  class Questionnaire < ActiveRecord::Base
    self.table_name = "prospective_questionnaire"
  end

  def up
    create_table :prospective_questionnaire, id: { type: :bigint, unsigned: true } do |t|
      t.string :title, null: false
      t.boolean :active, null: false, default: false
      t.text :content, null: false
      t.bigint :created_by_person_id
      t.bigint :updated_by_person_id
      t.timestamps

      t.index :active
      t.index :created_by_person_id
      t.index :updated_by_person_id
    end

    add_foreign_key :prospective_questionnaire, :person, column: :created_by_person_id, on_delete: :nullify
    add_foreign_key :prospective_questionnaire, :person, column: :updated_by_person_id, on_delete: :nullify

    add_column :prospective_application, :prospective_questionnaire_id, :bigint, unsigned: true
    add_index :prospective_application, :prospective_questionnaire_id
    add_foreign_key :prospective_application, :prospective_questionnaire

    now = Time.current
    Questionnaire.insert!({
      title: INITIAL_TITLE,
      active: true,
      content: JSON.generate(INITIAL_CONTENT),
      created_at: now,
      updated_at: now
    })
  end

  def down
    remove_foreign_key :prospective_application, :prospective_questionnaire
    remove_index :prospective_application, :prospective_questionnaire_id
    remove_column :prospective_application, :prospective_questionnaire_id

    drop_table :prospective_questionnaire
  end
end
