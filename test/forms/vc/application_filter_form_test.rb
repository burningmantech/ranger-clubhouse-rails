# frozen_string_literal: true

require "test_helper"

class Vc::ApplicationFilterFormTest < ActiveSupport::TestCase
  test "GROUP_INCOMPLETE matches email-verify and complete-application only" do
    verify = ProspectiveApplication.new(email: "v@example.com", year: 2026,
                                        status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY)
    completing = ProspectiveApplication.new(email: "c@example.com", year: 2026,
                                            status: ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION)
    pending = ProspectiveApplication.new(email: "p@example.com", year: 2026,
                                         status: ProspectiveApplication::STATUS_PENDING)
    queued = ProspectiveApplication.new(email: "q@example.com", year: 2026,
                                        status: ProspectiveApplication::STATUS_QUEUED)
    held = ProspectiveApplication.new(email: "h@example.com", year: 2026,
                                      status: ProspectiveApplication::STATUS_HOLD_PII_ISSUE)

    form = Vc::ApplicationFilterForm.new(status: Vc::ApplicationFilterForm::GROUP_INCOMPLETE)
    result = form.apply([verify, completing, pending, queued, held])

    assert_equal [verify, completing], result
    assert_equal "incomplete", form.description([])
  end

  test "staleness sort falls back to updated_at when updated_by_person_at is blank" do
    oldest = ProspectiveApplication.new(email: "oldest@example.com", year: 2026,
                                        status: ProspectiveApplication::STATUS_PENDING,
                                        updated_by_person_at: nil,
                                        updated_at: Time.zone.local(2026, 4, 1, 10, 0, 0))
    middle = ProspectiveApplication.new(email: "middle@example.com", year: 2026,
                                        status: ProspectiveApplication::STATUS_PENDING,
                                        updated_by_person_at: Time.zone.local(2026, 4, 5, 10, 0, 0),
                                        updated_at: Time.zone.local(2026, 4, 5, 10, 0, 0))
    newest = ProspectiveApplication.new(email: "newest@example.com", year: 2026,
                                        status: ProspectiveApplication::STATUS_PENDING,
                                        updated_by_person_at: nil,
                                        updated_at: Time.zone.local(2026, 4, 10, 10, 0, 0))

    form = Vc::ApplicationFilterForm.new(status: ProspectiveApplication::STATUS_PENDING)

    assert_equal [oldest, middle, newest], form.apply([newest, middle, oldest])
  end

  test "STATUS_QUEUED matches queued rows only and stays out of other groups" do
    queued = ProspectiveApplication.new(email: "q@example.com", year: 2027,
                                        status: ProspectiveApplication::STATUS_QUEUED)
    pending = ProspectiveApplication.new(email: "p@example.com", year: 2027,
                                         status: ProspectiveApplication::STATUS_PENDING)
    verify = ProspectiveApplication.new(email: "v@example.com", year: 2027,
                                        status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY)
    held = ProspectiveApplication.new(email: "h@example.com", year: 2027,
                                      status: ProspectiveApplication::STATUS_HOLD_PII_ISSUE)
    rows = [queued, pending, verify, held]

    queued_form = Vc::ApplicationFilterForm.new(status: ProspectiveApplication::STATUS_QUEUED)
    assert_equal [queued], queued_form.apply(rows)
    assert_equal "queued", queued_form.description([])

    [
      ProspectiveApplication::STATUS_PENDING,
      Vc::ApplicationFilterForm::GROUP_INCOMPLETE,
      Vc::ApplicationFilterForm::GROUP_CALLSIGN,
      Vc::ApplicationFilterForm::GROUP_HELD,
      Vc::ApplicationFilterForm::GROUP_REJECTED
    ].each do |other_status|
      assert_not_includes Vc::ApplicationFilterForm.new(status: other_status).apply(rows), queued
    end
  end
end
