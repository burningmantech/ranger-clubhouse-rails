# frozen_string_literal: true

require "test_helper"
require Rails.root.join("db/migrate/20261218214500_add_uuid_to_prospective_application.rb")

class ProspectiveApplicationUuidTest < ActiveSupport::TestCase
  UUID_V7_REGEXP = /\A\h{8}-\h{4}-7\h{3}-[89ab]\h{3}-\h{12}\z/

  setup do
    Current.reset
    Current.person = person(:auditor_ranger)
  end

  teardown do
    Current.reset
  end

  test "a new application gets a unique UUID v7 by default" do
    first = ProspectiveApplication.create!(email: "first.uuid@example.com", year: 2026)
    second = ProspectiveApplication.create!(email: "second.uuid@example.com", year: 2026)

    assert_match UUID_V7_REGEXP, first.uuid
    assert_match UUID_V7_REGEXP, second.uuid
    assert_not_equal first.uuid, second.uuid
  end

  test "uuid is required on create and cannot be cleared on update" do
    blank_new = ProspectiveApplication.new(email: "blank.uuid@example.com", year: 2026, uuid: nil)
    assert_not blank_new.valid?
    assert blank_new.errors[:uuid].any?

    existing = ProspectiveApplication.create!(email: "keep.uuid@example.com", year: 2026)
    existing.uuid = nil
    assert_not existing.valid?
    assert existing.errors[:uuid].any?
  end

  test "a persisted row with a NULL uuid still saves updates" do
    application = ProspectiveApplication.create!(email: "rolling.deploy@example.com", year: 2026)
    application.update_column(:uuid, nil)
    assert_nil application.reload.uuid

    assert application.update(city: "Gerlach"), application.errors.full_messages.join(" ")
    assert_nil application.reload.uuid
    assert_equal "Gerlach", application.city
  end

  test "dup assigns a fresh UUID v7 instead of copying the original" do
    original = ProspectiveApplication.create!(email: "dup.uuid@example.com", year: 2026)
    copy = original.dup
    copy.year = 2025
    copy.save!

    assert_match UUID_V7_REGEXP, copy.uuid
    assert_not_equal original.uuid, copy.uuid
  end

  test "uuid has a unique index" do
    existing = ProspectiveApplication.create!(email: "unique.one@example.com", year: 2026)

    assert_raises(ActiveRecord::RecordNotUnique) do
      ProspectiveApplication.create!(email: "unique.two@example.com", year: 2026, uuid: existing.uuid)
    end
  end

  test "creating, updating, and destroying an application writes no UUID into action_logs" do
    ActionLog.delete_all

    application = nil
    assert_difference "ActionLog.count", 1 do
      application = ProspectiveApplication.create!(email: "audit.uuid@example.com", year: 2026)
    end

    create_log = ActionLog.order(:id).last
    assert_equal "prospective-application-create", create_log.event
    assert_not create_log.data.key?("uuid")
    assert_no_match application.uuid, create_log.data.to_json

    new_uuid = SecureRandom.uuid_v7
    assert_no_difference %w[ActionLog.count ProspectiveApplicationLog.count] do
      application.update!(uuid: new_uuid)
    end

    assert_difference "ActionLog.count", 1 do
      application.destroy!
    end

    delete_log = ActionLog.order(:id).last
    assert_equal "prospective-application-delete", delete_log.event
    assert_not delete_log.data.key?("uuid")
    assert_no_match new_uuid, delete_log.data.to_json
  end

  test "migration backfill assigns a UUID v7 to every NULL row with no audit or log rows" do
    kept = ProspectiveApplication.create!(email: "already.has.uuid@example.com", year: 2026)
    kept_uuid = kept.uuid
    missing = prospective_application(:pending_qualified)
    assert_nil missing.uuid, "fixtures are loaded without a uuid"

    assert_no_difference %w[ActionLog.count ProspectiveApplicationLog.count] do
      AddUuidToProspectiveApplication.new.send(:backfill_uuids)
    end

    assert_equal 0, ProspectiveApplication.where(uuid: nil).count
    assert_equal kept_uuid, kept.reload.uuid

    uuids = ProspectiveApplication.pluck(:uuid)
    assert_equal uuids.uniq.length, uuids.length
    uuids.each { |value| assert_match UUID_V7_REGEXP, value }

    # A second run leaves existing UUIDs untouched.
    before = ProspectiveApplication.order(:id).pluck(:id, :uuid)
    assert_no_difference %w[ActionLog.count ProspectiveApplicationLog.count] do
      AddUuidToProspectiveApplication.new.send(:backfill_uuids)
    end
    assert_equal before, ProspectiveApplication.order(:id).pluck(:id, :uuid)
  end

  test "search_for_applications matches by UUID or BPGUID" do
    by_uuid = ProspectiveApplication.create!(email: "uuid.search@example.com", year: 2026)
    bpguid = "11111111-2222-4333-8444-555555555555"
    by_bpguid = ProspectiveApplication.create!(email: "bpguid.search@example.com", year: 2025, bpguid:)

    assert_equal [by_uuid], ProspectiveApplication.search_for_applications(by_uuid.uuid)
    assert_equal [by_uuid], ProspectiveApplication.search_for_applications(by_uuid.uuid.upcase)
    assert_equal [by_bpguid], ProspectiveApplication.search_for_applications(bpguid)
    assert_equal [by_bpguid], ProspectiveApplication.search_for_applications(bpguid.upcase)
    assert_empty ProspectiveApplication.search_for_applications(SecureRandom.uuid_v7)
  end
end
