# frozen_string_literal: true

# Deletes the stored values of five settings taken off the Settings page
# because nothing reads them: three went with the mailers that were never sent,
# and the two Moodle course ids were replaced by the online course records
# (owner's ruling, 2027-01-01). None is a credential.
class RemoveFiveUnusedSettings < ActiveRecord::Migration[8.1]
  NAMES = %w[
    MailingListUpdateRequestEmail
    MealDates
    MoodleFullCourseId
    MoodleHalfCourseId
    PhotosExpiredEmail
  ].freeze

  class MigrationSetting < ActiveRecord::Base
    self.table_name = "setting"
  end

  def up
    MigrationSetting.where(name: NAMES).delete_all
  end

  # The values are gone. An older release reads a missing row as unset.
  def down
  end
end
