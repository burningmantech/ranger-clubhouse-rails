# frozen_string_literal: true

require "test_helper"

# Verifies that an applicant saving answers with nobody signed in leaves
# updated_by_person_id and updated_by_person_at untouched while still writing
# anonymous ProspectiveApplicationLog and ActionLog rows (without uuid).
class ProspectiveApplicationAnonymousSaveTest < ActiveSupport::TestCase
  setup do
    Current.reset
  end

  teardown do
    Current.reset
  end

  test "anonymous save leaves updated_by_person fields nil when previously nil and writes anonymous audit rows" do
    application = ProspectiveApplication.create!(
      email: "anon.save@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION,
      prospective_questionnaire: prospective_questionnaire(:active_default)
    )
    assert_nil application.updated_by_person_id
    assert_nil application.updated_by_person_at

    form = VolunteerApplicationForm.new(why_volunteer: "I want to support Black Rock City as a Ranger.")
    assert_difference ["ProspectiveApplicationLog.count", "ActionLog.count"], 1 do
      assert form.save_step(application, :why_volunteer)
    end

    application.reload
    assert_equal "I want to support Black Rock City as a Ranger.", application.why_volunteer
    assert_nil application.updated_by_person_id
    assert_nil application.updated_by_person_at

    app_log = application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_UPDATED).last
    assert_not_nil app_log
    assert_nil app_log.person_id
    assert_equal ["", "I want to support Black Rock City as a Ranger."], app_log.data["why_volunteer"]
    assert_not app_log.data.key?("uuid")

    action_log = ActionLog.where(event: "prospective-application-update").order(:id).last
    assert_not_nil action_log
    assert_nil action_log.person_id
    assert_not action_log.data.key?("uuid")
  end

  test "anonymous save preserves existing updated_by_person_id and updated_by_person_at stamped by a VC" do
    vc = person(:active_ranger)
    vc_time = Time.zone.local(2026, 5, 10, 9, 30, 0)

    application = ProspectiveApplication.create!(
      email: "vc.stamped@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION,
      prospective_questionnaire: prospective_questionnaire(:active_default),
      updated_by_person_id: vc.id,
      updated_by_person_at: vc_time
    )

    form = VolunteerApplicationForm.new(known_rangers: "Dusty Trails")
    assert form.save_step(application, :known_rangers)

    application.reload
    assert_equal "Dusty Trails", application.known_rangers
    assert_equal vc.id, application.updated_by_person_id
    assert_equal vc_time, application.updated_by_person_at
  end
end
