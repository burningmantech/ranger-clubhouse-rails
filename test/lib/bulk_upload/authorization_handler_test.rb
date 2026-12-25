# frozen_string_literal: true

require "test_helper"

class BulkUpload::AuthorizationHandlerTest < ActiveSupport::TestCase
  include AuthorizationTestHelper

  setup do
    PersonAuthorization.delete_all
    ActionLog.delete_all
    Current.reset
    @admin = person(:active_ranger)
    @target = person(:echelon_ranger)
    @other = person(:inactive_ranger)
    Current.person = @admin
  end

  teardown { Current.reset }

  def action_for(id)
    BulkUpload::Action.new(id:, label: id, help: "callsign", handler: BulkUpload::AuthorizationHandler)
  end

  test "raises for an unknown action id" do
    assert_raises(ArgumentError) do
      BulkUpload::AuthorizationHandler.new(action: action_for("bogus_flag"), reason: "test")
    end
  end

  test "each action records a manual authorization with actor and reason in action_logs" do
    {
      "org_vehicle_insurance" => PersonAuthorization::ORG_VEHICLE_INSURANCE,
      "mvr_eligible" => PersonAuthorization::MVR_ELIGIBLE,
      "may_request_stickers" => PersonAuthorization::PERSONAL_VEHICLE
    }.each do |action_id, type|
      batch = BulkUpload::Batch.new(action: action_for(action_id), records: @target.callsign,
                                    reason: "Uploaded #{action_id}")
      assert_equal 1, batch.changing.size

      outcome = batch.apply!
      assert_equal 1, outcome.changed.size
      assert_not outcome.failed?

      row = PersonAuthorization.find_by!(
        person_id: @target.id,
        year: Current.year,
        authorization_type: type,
        authorized_thru: PersonAuthorization::MANUAL,
        entity_id: PersonAuthorization::NO_ENTITY
      )
      assert_equal @admin.id, row.authorized_by_id
      assert_not_nil row.authorized_at

      log = ActionLog.where(event: "person-authorization-create", target_person_id: @target.id).order(:id).last
      assert_equal @admin.id, log.person_id
      assert_equal "Uploaded #{action_id}", log.message
    end
  end

  test "repeat manual authorization is skipped as no_change and unknown callsigns fail resolution" do
    record_authorization(@target, PersonAuthorization::ORG_VEHICLE_INSURANCE, year: Current.year,
                         thru: PersonAuthorization::MANUAL)

    batch = BulkUpload::Batch.new(
      action: action_for("org_vehicle_insurance"),
      records: "#{@target.callsign}\nNoSuchRanger",
      reason: "repeat check"
    )

    assert_empty batch.changing
    assert_equal 1, batch.skipping.size
    assert_equal :no_change, batch.skipping.first.verdict
    assert_equal 1, batch.problems.size
    assert_equal :not_found, batch.problems.first.verdict
  end

  test "a person eligible through a team can still be given a manual authorization" do
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, year: Current.year,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: 42)

    batch = BulkUpload::Batch.new(action: action_for("mvr_eligible"), records: @target.callsign,
                                  reason: "manual override")
    assert_equal 1, batch.changing.size

    batch.apply!
    assert PersonAuthorization.exists?(
      person_id: @target.id, year: Current.year,
      authorization_type: PersonAuthorization::MVR_ELIGIBLE,
      authorized_thru: PersonAuthorization::MANUAL
    )
  end

  test "preload checks existing manual rows in one query regardless of batch size" do
    entries = [@target, @other].map { |p| BulkUpload::Entry.new(raw: p.callsign, data: [], person: p) }
    handler = BulkUpload::AuthorizationHandler.new(action: action_for("mvr_eligible"), reason: "test")

    assert_queries_count(1) { handler.preload(entries) }
  end
end
