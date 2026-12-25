# frozen_string_literal: true

require "test_helper"

class MilestonesTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers
  include AuthorizationTestHelper

  # Regression: this branch called the view-only `setting` helper, raising
  # NameError whenever an active person had worked a TS Mentor shift during
  # the event period.
  test "surfaces the TS mentor survey url when the person worked a mentor shift during the event" do
    person = person(:active_ranger)

    mentor = Position.create!(id: Position::TROUBLESHOOTER_MENTOR, title: "Troubleshooter Mentor")
    Timesheet.create!(
      person:,
      position: mentor,
      on_duty: Time.zone.local(2026, 8, 31, 10, 0, 0),
      off_duty: Time.zone.local(2026, 8, 31, 16, 0, 0),
      review_status: "verified",
      additional_notes: "test shift"
    )
    Setting.find_or_create_by(name: Setting::TROUBLESHOOTER_MENTOR_SURVEY_URL).update!(value: "https://example.com/ts-survey")

    milestones = travel_to Time.zone.local(2026, 9, 1, 12, 0, 0) do
      Milestones.build_for_person(person)
    end

    assert milestones.ts_mentor_worked
    assert_equal "https://example.com/ts-survey", milestones.ts_mentor_survey_url
  end

  test "reads vehicle authorizations from person_authorization for the current year" do
    person = person(:active_ranger)
    PersonAuthorization.where(person_id: person.id).delete_all
    record_authorization(person, PersonAuthorization::ORG_VEHICLE_INSURANCE, year: 2026)
    record_authorization(person, PersonAuthorization::MVR_ELIGIBLE, year: 2026)
    record_authorization(person, PersonAuthorization::PERSONAL_VEHICLE, year: 2026)

    milestones = travel_to Time.zone.local(2026, 7, 1, 12, 0, 0) do
      Milestones.build_for_person(person)
    end

    assert milestones.org_vehicle_insurance
    assert milestones.mvr_eligible
    assert milestones.pvr_eligible
  end
end
