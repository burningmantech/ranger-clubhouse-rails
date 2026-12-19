# frozen_string_literal: true

require "test_helper"

# Only the unassigned state has ever had a snapshot behind it, which is how the
# other two drifted into three different presentations of one idea.
class Vc::ApplicationsHelperTest < ActionView::TestCase
  include Vc::ApplicationsHelper
  include UiComponents::BadgeHelper

  setup do
    @viewer = person(:auditor_ranger)
    @other = person(:active_ranger)
    @application = prospective_application(:pending_qualified)
  end

  test "an application assigned to the viewer names them, not their callsign" do
    @application.assigned_person_id = @viewer.id

    assert_equal "Assigned to you.", application_assignment_note(@application, @viewer)
  end

  test "an application assigned to someone else names them" do
    @application.assigned_person_id = @other.id

    assert_equal "Assigned to #{@other.callsign}.", application_assignment_note(@application, @viewer)
  end

  # "unsigned" for most of this file's life. An application is assigned or not;
  # nobody signs one.
  test "an unassigned application says unassigned" do
    @application.assigned_person_id = nil

    assert_equal "Application is unassigned.", application_assignment_note(@application, @viewer)
  end

  # The hero description is one sentence in the panel's own style: no ink, no
  # weight, no size of its own.
  test "every state is plain text" do
    [@viewer.id, @other.id, nil].each do |assignee|
      @application.assigned_person_id = assignee

      assert_no_match(/</, application_assignment_note(@application, @viewer))
    end
  end

  # ui_badge has no info or neutral variant; asking for one fell back silently.
  test "the waiting statuses ask for a badge variant that exists" do
    html = application_status_badge(ProspectiveApplication::STATUS_PENDING)

    assert_includes html, "badge-secondary"
    assert_includes application_status_badge(ProspectiveApplication::STATUS_HANDLE_CHECK), "badge-secondary"
  end

  test "filter chips name each narrowing filter and widen just that one" do
    filter = Vc::ApplicationFilterForm.new(status: Vc::ApplicationFilterForm::GROUP_HELD, age: "young")

    chips = application_filter_chips(filter, [], 2026)

    assert_equal ["Status: On Hold", "Age: Is < 18"], chips.pluck(:label)
    status_url = CGI.unescape(chips.first[:url])
    assert_includes status_url, "filter[status]=all"
    assert_includes status_url, "filter[age]=young"
  end

  test "status_dashboard_groups includes the Incomplete bucket" do
    groups = status_dashboard_groups(pending: 2, incomplete: 3)
    incomplete = groups.find { |group| group[:filter] == Vc::ApplicationFilterForm::GROUP_INCOMPLETE }

    assert_not_nil incomplete
    assert_equal "Incomplete", incomplete[:label]
    assert_equal 3, incomplete[:count]
    assert_equal :secondary, incomplete[:variant]
  end

  test "application_checks treats blank answers on an incomplete application as neutral" do
    blank = ProspectiveApplication.new(
      email: "blank@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY
    )

    checks = application_checks(blank)
    assert_equal [:neutral, :neutral, :neutral, :neutral, :neutral], checks.map { |(state, _icon, _label), _anchor| state }
    assert_equal 0, application_checks_passed(checks)

    vetted = ProspectiveApplication.new(
      email: "vetted@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION,
      is_over_18: true,
      events_attended: "2024"
    )

    vetted_checks = application_checks(vetted)
    assert_equal [:success, :success, :neutral, :neutral, :neutral], vetted_checks.map { |(state, _icon, _label), _anchor| state }
    assert_equal 2, application_checks_passed(vetted_checks)
  end

  test "filter chips label the Incomplete status group" do
    filter = Vc::ApplicationFilterForm.new(status: Vc::ApplicationFilterForm::GROUP_INCOMPLETE)

    chips = application_filter_chips(filter, [], 2026)

    assert_equal ["Status: Incomplete"], chips.pluck(:label)
  end

  test "status_dashboard_groups includes the Queued bucket" do
    groups = status_dashboard_groups(pending: 2, queued: 4)
    queued = groups.find { |group| group[:filter] == ProspectiveApplication::STATUS_QUEUED }

    assert_not_nil queued
    assert_equal "Queued", queued[:label]
    assert_equal 4, queued[:count]
    assert_equal :secondary, queued[:variant]
  end

  test "filter chips label the Queued status" do
    filter = Vc::ApplicationFilterForm.new(status: ProspectiveApplication::STATUS_QUEUED)

    chips = application_filter_chips(filter, [], 2027)

    assert_equal ["Status: Queued"], chips.pluck(:label)
  end
end
