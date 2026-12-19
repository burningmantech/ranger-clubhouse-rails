# frozen_string_literal: true

require "test_helper"

class ProspectiveApplicationHoldHelpersTest < ActiveSupport::TestCase
  test "ready_to_approve_after_pii? is true only when callsign is approved, PII is complete, and status is pending or pii-issue" do
    base = {
      email: "pii.ready@example.com",
      year: 2026,
      first_name: "Maya",
      last_name: "Sandstorm",
      street: "123 Playa Way",
      city: "Reno",
      state: "NV",
      postal_code: "89501",
      country: "US",
      phone: "+17755550199",
      approved_handle: "Moonbeam"
    }

    assert ProspectiveApplication.new(base.merge(status: ProspectiveApplication::STATUS_PENDING)).ready_to_approve_after_pii?
    assert ProspectiveApplication.new(base.merge(status: ProspectiveApplication::STATUS_HOLD_PII_ISSUE)).ready_to_approve_after_pii?

    assert_not ProspectiveApplication.new(base.merge(status: ProspectiveApplication::STATUS_PENDING, approved_handle: "")).ready_to_approve_after_pii?
    assert_not ProspectiveApplication.new(base.merge(status: ProspectiveApplication::STATUS_HOLD_PII_ISSUE, approved_handle: "")).ready_to_approve_after_pii?
    assert_not ProspectiveApplication.new(base.merge(status: ProspectiveApplication::STATUS_PENDING, phone: "")).ready_to_approve_after_pii?
    assert_not ProspectiveApplication.new(base.merge(status: ProspectiveApplication::STATUS_HOLD_PII_ISSUE, street: "")).ready_to_approve_after_pii?
    assert_not ProspectiveApplication.new(base.merge(status: ProspectiveApplication::STATUS_APPROVED)).ready_to_approve_after_pii?
    assert_not ProspectiveApplication.new(base.merge(status: ProspectiveApplication::STATUS_CREATED)).ready_to_approve_after_pii?
    assert_not ProspectiveApplication.new(base.merge(status: ProspectiveApplication::STATUS_HANDLE_CHECK)).ready_to_approve_after_pii?
  end

  test "rejected_handle_list flattens handles across all rejection rounds" do
    empty_app = ProspectiveApplication.new(email: "empty@example.com", year: 2026)
    assert_equal [], empty_app.rejected_handle_list

    multi_app = ProspectiveApplication.new(
      email: "multi@example.com",
      year: 2026,
      rejected_handles: [
        { "handles" => ["Sunburst", "PlayaFox"], "message" => "Round 2" },
        { "handles" => ["Dusty Dawn", ""], "message" => "Round 1" }
      ]
    )
    assert_equal ["Sunburst", "PlayaFox", "Dusty Dawn"], multi_app.rejected_handle_list
  end
end
