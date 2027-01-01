# frozen_string_literal: true

require "test_helper"

# The photo retention rule (owner's ruling, 2026-12-31): a rejected photo goes
# three months after its rejection, or seven days after it once a newer photo
# of the person is approved; an upload nobody submitted goes after three hours.
class PhotoCleanupJobTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    travel_to Time.zone.local(2026, 6, 15, 12, 0, 0)
    Current.reset
    PersonPhoto.destroy_all
    @person = person(:active_ranger)
    @other = person(:echelon_ranger)
  end

  test "a rejected photo is deleted three months after its rejection" do
    expired = create_photo(PersonPhoto::REJECTED, created_at: 1.year.ago, reviewed_at: 3.months.ago - 1.minute)
    kept = create_photo(PersonPhoto::REJECTED, created_at: 1.year.ago, reviewed_at: 3.months.ago + 1.minute)

    PhotoCleanupJob.perform_now

    assert_not PersonPhoto.exists?(expired.id)
    assert PersonPhoto.exists?(kept.id)
  end

  test "a rejected photo with no review time counts from its upload" do
    expired = create_photo(PersonPhoto::REJECTED, created_at: 3.months.ago - 1.minute, reviewed_at: nil)
    kept = create_photo(PersonPhoto::REJECTED, created_at: 3.months.ago + 1.minute, reviewed_at: nil)

    PhotoCleanupJob.perform_now

    assert_not PersonPhoto.exists?(expired.id)
    assert PersonPhoto.exists?(kept.id)
  end

  test "a newer approved photo shortens a rejected photo's time to seven days" do
    superseded = create_photo(PersonPhoto::REJECTED, created_at: 20.days.ago, reviewed_at: 7.days.ago - 1.minute)
    too_soon = create_photo(PersonPhoto::REJECTED, created_at: 20.days.ago, reviewed_at: 7.days.ago + 1.minute)
    approved = create_photo(PersonPhoto::APPROVED, created_at: 10.days.ago, reviewed_at: 9.days.ago)

    # The other person's approved photo is older than their rejected one, so it supersedes nothing.
    older_approved = create_photo(PersonPhoto::APPROVED, person: @other, created_at: 30.days.ago, reviewed_at: 29.days.ago)
    not_superseded = create_photo(PersonPhoto::REJECTED, person: @other, created_at: 20.days.ago, reviewed_at: 8.days.ago)

    PhotoCleanupJob.perform_now

    assert_not PersonPhoto.exists?(superseded.id)
    [too_soon, approved, older_approved, not_superseded].each { |photo| assert PersonPhoto.exists?(photo.id) }
  end

  test "an upload nobody submitted is deleted after three hours, and no other pending or approved photo is" do
    abandoned = create_photo(PersonPhoto::UPLOADED, created_at: 3.hours.ago - 1.minute)
    in_hand = create_photo(PersonPhoto::UPLOADED, created_at: 3.hours.ago + 1.minute)
    submitted = create_photo(PersonPhoto::SUBMITTED, created_at: 1.year.ago)
    approved = create_photo(PersonPhoto::APPROVED, created_at: 2.years.ago, reviewed_at: 2.years.ago)
    archived = create_photo(PersonPhoto::ARCHIVED, created_at: 3.years.ago, reviewed_at: 3.years.ago)

    PhotoCleanupJob.perform_now

    assert_not PersonPhoto.exists?(abandoned.id)
    [in_hand, submitted, approved, archived].each { |photo| assert PersonPhoto.exists?(photo.id) }
  end

  test "a deleted photo's file is purged and the deletion is in the Action Log" do
    expired = create_photo(PersonPhoto::REJECTED, created_at: 1.year.ago, reviewed_at: 4.months.ago)
    expired.original.attach(io: StringIO.new("jpeg"), filename: "original.jpg", content_type: "image/jpeg")
    blob = expired.original.blob

    assert_enqueued_with(job: ActiveStorage::PurgeJob, args: [blob]) { PhotoCleanupJob.perform_now }

    entry = ActionLog.find_by!(event: "person-photo-expire", target_person_id: @person.id)
    assert_nil entry.person_id
    assert_equal "Expired rejected photo deleted", entry.message
    assert_equal expired.id, entry.data["person_photo_id"]
  end

  test "a photo's age runs from its upload time where the row has one" do
    abandoned = create_photo(PersonPhoto::UPLOADED, created_at: 1.hour.ago, uploaded_at: 3.hours.ago - 1.minute)
    in_hand = create_photo(PersonPhoto::UPLOADED, created_at: 1.day.ago, uploaded_at: 1.hour.ago)
    # The approved photo was uploaded after the rejected one, though its row is older.
    superseded = create_photo(PersonPhoto::REJECTED, created_at: 20.days.ago, uploaded_at: 20.days.ago,
                                                     reviewed_at: 8.days.ago)
    create_photo(PersonPhoto::APPROVED, created_at: 30.days.ago, uploaded_at: 10.days.ago, reviewed_at: 9.days.ago)

    PhotoCleanupJob.perform_now

    [abandoned, superseded].each { |photo| assert_not PersonPhoto.exists?(photo.id) }
    assert PersonPhoto.exists?(in_hand.id)
  end

  # The run reads its list first and deletes one photo at a time: a photo
  # approved, submitted or deleted in between is no longer due.
  test "a photo that changed after the run read it is left alone" do
    approved = create_photo(PersonPhoto::REJECTED, created_at: 1.year.ago, reviewed_at: 4.months.ago)
    submitted = create_photo(PersonPhoto::UPLOADED, created_at: 1.day.ago)
    gone = create_photo(PersonPhoto::UPLOADED, created_at: 1.day.ago)
    stale = [approved, submitted, gone].map { |photo| PersonPhoto.find(photo.id) }

    PersonPhoto.where(id: approved.id).update_all(status: PersonPhoto::APPROVED)
    PersonPhoto.where(id: submitted.id).update_all(status: PersonPhoto::SUBMITTED)
    PersonPhoto.where(id: gone.id).delete_all

    stale.each { |photo| assert_not photo.expire!, photo.id }
    assert_equal [PersonPhoto::APPROVED, PersonPhoto::SUBMITTED],
                 PersonPhoto.where(id: [approved.id, submitted.id]).order(:id).pluck(:status)
    assert_not ActionLog.exists?(event: "person-photo-expire")
  end

  private

  def create_photo(status, person: @person, created_at:, reviewed_at: nil, uploaded_at: nil)
    PersonPhoto.create!(person:, status:, image_filename: "", orig_filename: "", created_at:, reviewed_at:,
                        uploaded_at:)
  end
end
