# frozen_string_literal: true

require "test_helper"

class VolunteerApplicationLinkTest < ActiveSupport::TestCase
  test "maps each status to its link mode and permitted parameters" do
    complete = ProspectiveApplication.new(status: ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION)
    complete_link = VolunteerApplicationLink.new(complete)
    assert_equal :complete_application, complete_link.mode
    assert_not complete_link.hold?
    assert_equal({ volunteer_application_form: [:why_volunteer] }, complete_link.permitted_params_spec("why_volunteer"))
    assert_nil complete_link.permitted_params_spec("events_attended")

    [ProspectiveApplication::STATUS_PENDING, ProspectiveApplication::STATUS_QUEUED].each do |status|
      link = VolunteerApplicationLink.new(ProspectiveApplication.new(status:))
      assert_equal :received, link.mode
      assert_equal({ volunteer_vetting_form: [years: []] }, link.permitted_params_spec("events_attended"))
      assert_equal({ volunteer_application_form: VolunteerApplicationForm::CONTACT_ATTRIBUTES },
                   link.permitted_params_spec("contact_details"))
    end

    qual_link = VolunteerApplicationLink.new(
      ProspectiveApplication.new(status: ProspectiveApplication::STATUS_HOLD_QUALIFICATION_ISSUE)
    )
    assert_equal :hold, qual_link.mode
    assert_equal "events_attended", qual_link.hold_spec.step
    assert_equal ProspectiveApplication::STATUS_PENDING, qual_link.hold_spec.next_status
    assert_equal({ volunteer_vetting_form: [years: []] }, qual_link.permitted_params_spec("why_volunteer"))
    assert_equal({}, qual_link.extra_hold_attributes)

    pii_link = VolunteerApplicationLink.new(
      ProspectiveApplication.new(status: ProspectiveApplication::STATUS_HOLD_PII_ISSUE)
    )
    assert_equal :hold, pii_link.mode
    assert_equal "contact_details", pii_link.hold_spec.step
    assert_equal ProspectiveApplication::STATUS_PENDING, pii_link.hold_spec.next_status
    assert_equal({ volunteer_application_form: VolunteerApplicationForm::CONTACT_ATTRIBUTES },
                 pii_link.permitted_params_spec("why_volunteer"))
    assert_equal({}, pii_link.extra_hold_attributes)

    why_link = VolunteerApplicationLink.new(
      ProspectiveApplication.new(status: ProspectiveApplication::STATUS_HOLD_WHY_RANGER_QUESTION)
    )
    assert_equal :hold, why_link.mode
    assert_equal "why_volunteer", why_link.hold_spec.step
    assert_equal "why_volunteer", why_link.form_step
    assert_equal ProspectiveApplication::STATUS_PENDING, why_link.hold_spec.next_status
    assert_equal({ volunteer_application_form: [:why_volunteer] }, why_link.permitted_params_spec("contact_details"))
    assert_equal({ why_volunteer_review: ProspectiveApplication::WHY_VOLUNTEER_REVIEW_UNREVIEWED },
                 why_link.extra_hold_attributes)

    more_handles_link = VolunteerApplicationLink.new(
      ProspectiveApplication.new(status: ProspectiveApplication::STATUS_MORE_HANDLES)
    )
    assert_equal :hold, more_handles_link.mode
    assert_equal "more_handles", more_handles_link.hold_spec.step
    assert_equal "handles", more_handles_link.form_step
    assert_equal ProspectiveApplication::STATUS_HANDLE_CHECK, more_handles_link.hold_spec.next_status
    assert_equal({ volunteer_application_form: VolunteerApplicationForm::HANDLE_ATTRIBUTES },
                 more_handles_link.permitted_params_spec("why_volunteer"))
    assert_equal({}, more_handles_link.extra_hold_attributes)

    [
      ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY,
      ProspectiveApplication::STATUS_HOLD_AGE_ISSUE,
      ProspectiveApplication::STATUS_HOLD_RRN_CHECK,
      ProspectiveApplication::STATUS_HANDLE_CHECK,
      ProspectiveApplication::STATUS_APPROVED,
      ProspectiveApplication::STATUS_CREATED,
      ProspectiveApplication::STATUS_REJECT_PRE_BONK,
      ProspectiveApplication::STATUS_REJECT_UBERBONKED,
      ProspectiveApplication::STATUS_REJECT_TOO_YOUNG,
      ProspectiveApplication::STATUS_DUPLICATE
    ].each do |status|
      link = VolunteerApplicationLink.new(ProspectiveApplication.new(status:))
      assert_equal :status_only, link.mode, "expected #{status} to be status_only"
      assert_nil link.permitted_params_spec("why_volunteer")
    end
  end
end
