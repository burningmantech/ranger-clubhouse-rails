# frozen_string_literal: true

# Deletes the photos that will never be a person's photo once their time is up,
# files included: rejected photos and uploads nobody submitted
# (PersonPhoto.delete_expired!; owner's ruling, 2026-12-31).
class PhotoCleanupJob < ApplicationJob
  def perform
    count = PersonPhoto.delete_expired!.size
    Rails.logger.info("Photo cleanup deleted #{count} #{"photo".pluralize(count)}")
  end
end
