# frozen_string_literal: true

require "application_system_test_case"

# Verifies Live mode row disclosure (lazy Turbo Frame loading via toggle_controller)
# and live_log_controller.js handling of paired summary + detail rows in a real browser.
class Admin::ActionLogsLiveTest < ApplicationSystemTestCase
  include TimesheetAdminTestHelper # ensure_role / grant_role

  setup do
    @admin = person(:auditor_ranger)
    @actor = person(:active_ranger)
    @target = person(:prospective_ranger)
    ensure_role(Role::ADMIN, "Admin")
    grant_role(@admin, Role::ADMIN)
    ActionLog.delete_all
    sign_in(@admin)
  end

  test "expanding a Live entry lazy-loads its metadata, related records, data, and roles" do
    slot = Slot.create!(
      position: positions(:mentor_lead),
      begins: Time.zone.local(2026, 4, 9, 9, 0, 0),
      ends: Time.zone.local(2026, 4, 9, 11, 0, 0),
      max: 10
    )
    row = ActionLog.create!(
      event: "person-role-add",
      person: @actor,
      target_person: @target,
      ip: "127.0.0.1",
      user_agent: "Mozilla/5.0 (Macintosh; Intel Mac OS X) AppleWebKit/537.36 Chrome/123.0 Safari/537.36",
      message: "Granted admin access",
      data: {
        "team_id" => teams(:mentor_cadre).id,
        "position_id" => positions(:mentor_lead).id,
        "slot_id" => slot.id,
        "role_ids" => [Role::ADMIN]
      },
      created_at: Time.zone.local(2026, 4, 9, 8, 30, 15)
    )

    visit admin_action_logs_path(mode: "live")

    assert_selector "tr#action-log-live-#{row.id}"
    assert_selector "tr#action-log-detail-#{row.id}.hidden", visible: :all

    toggle = find("tr#action-log-live-#{row.id} button[data-controller='toggle']")
    assert_equal "false", toggle["aria-expanded"]

    toggle.click

    assert_equal "true", toggle["aria-expanded"]
    within "tr#action-log-detail-#{row.id}" do
      assert_text "127.0.0.1"
      assert_text "Chrome • 123.0 • macOS"
      assert_text "Related Records"
      assert_text "##{slot.id} · Mentor Lead"
      assert_text "##{positions(:mentor_lead).id} · Mentor Lead"
      assert_text "##{teams(:mentor_cadre).id} · Mentor Cadre"
      assert_text %("slot_id": #{slot.id})
      assert_text "Role ##{Role::ADMIN} · Admin"
    end

    # Collapsing hides the row; re-expanding keeps the loaded content.
    toggle.click
    assert_equal "false", toggle["aria-expanded"]
    assert_selector "tr#action-log-detail-#{row.id}.hidden", visible: :all

    toggle.click
    assert_equal "true", toggle["aria-expanded"]
    assert_selector "tr#action-log-detail-#{row.id}:not(.hidden)", text: "127.0.0.1"
  end

  test "a late row arrives with its detail row, and the cap trims closed entries as pairs" do
    first = ActionLog.create!(event: "auth-login", person: @actor, message: "first", ip: "10.0.0.1")
    middle = ActionLog.create!(event: "auth-login", person: @actor, message: "middle", ip: "10.0.0.2")
    newest = ActionLog.create!(event: "auth-login", person: @actor, message: "newest", ip: "10.0.0.3")
    # Gone while the page loads, as a row still being saved is.
    middle_id = middle.id
    middle.delete

    visit admin_action_logs_path(mode: "live")

    assert_selector "tr#action-log-live-#{newest.id}"
    assert_selector "tr#action-log-live-#{first.id}"
    # The lookback reads entries, not <tr>s: the detail rows open no gaps.
    assert_selector "turbo-cable-stream-source[connected][data-since='#{newest.id}'][data-gaps='#{middle_id}']",
                    visible: :all

    # The feed itself delivers the late row, on top, and the controller moves
    # it and its detail row down to their place. Nothing here prepends a copy:
    # the feed's own row would replace one, collapsed, whenever its tick came.
    ActionLog.create!(id: middle_id, event: "auth-login", person: @actor, message: "late middle", ip: "10.0.0.2")

    assert_selector "#action-log-live-rows tr:nth-child(3)#action-log-live-#{middle_id}", wait: 10
    assert_equal row_ids(newest.id, middle_id, first.id), live_row_ids

    find("tr#action-log-live-#{middle_id} button[data-controller='toggle']").click
    assert_selector "tr#action-log-detail-#{middle_id}:not(.hidden)", text: "10.0.0.2"

    # Past the cap the oldest closed entry goes, both rows; the open one stays.
    execute_script("document.querySelector(\"[data-controller='live-log']\").dataset.liveLogCapValue = '3'")
    prepend_entry(newest.id + 10)
    assert_no_selector "#action-log-live-#{first.id}", visible: :all
    assert_no_selector "#action-log-detail-#{first.id}", visible: :all
    assert_equal row_ids(newest.id + 10, newest.id, middle_id), live_row_ids

    # Closed, it is the oldest again and goes with the next arrival.
    find("tr#action-log-live-#{middle_id} button[data-controller='toggle']").click
    prepend_entry(newest.id + 11)
    assert_no_selector "#action-log-live-#{middle_id}", visible: :all
    assert_equal row_ids(newest.id + 11, newest.id + 10, newest.id), live_row_ids
  end

  private

  def row_ids(*ids) = ids.flat_map { |id| ["action-log-live-#{id}", "action-log-detail-#{id}"] }

  def live_row_ids = evaluate_script('[...document.querySelectorAll("#action-log-live-rows tr")].map(r => r.id)')

  # A summary row and its detail row on top of the list, as a tick's prepend
  # leaves them. The ids are past every row in the table, so the feed never
  # sends rows of its own for them.
  def prepend_entry(id)
    execute_script(<<~JS)
      const wrapper = document.createElement("tbody")
      wrapper.innerHTML = `
        <tr id="action-log-live-#{id}"><td>t</td><td>a</td><td>—</td><td>e</td><td>m</td></tr>
        <tr id="action-log-detail-#{id}" class="table-detail-row hidden" aria-hidden="true"><td colspan="5"></td></tr>
      `
      document.getElementById("action-log-live-rows").prepend(...wrapper.children)
    JS
  end
end
