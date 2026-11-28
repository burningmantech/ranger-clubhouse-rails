# frozen_string_literal: true

# Loads the wording of the email a Cheetah Cub gets on being restored to
# active status. A template reaches a database only by being loaded, and no
# deploy step runs `rails mail_templates:load`, so without this the first
# graduation's email would fail. Loading again is safe: wording edited in the
# Clubhouse is left as it is.
class LoadCheetahCubGraduationMailTemplate < ActiveRecord::Migration[8.1]
  def up
    MailTemplateSeeds.load!
  end

  def down
    MailTemplate.where(tag: "cheetah_cub_graduation_mailer/notify").delete_all
  end
end
