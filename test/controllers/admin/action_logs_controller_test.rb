# frozen_string_literal: true

require "test_helper"

class Admin::ActionLogsControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TimesheetAdminTestHelper

  setup do
    Rails.cache.clear

    @admin = person(:auditor_ranger)
    @non_admin = person(:active_ranger)
    @actor = person(:active_ranger)
    @target = person(:prospective_ranger)

    ensure_role(Role::ADMIN, "Admin")
    grant_role(@admin, Role::ADMIN)
    # Creating a role logs a role-create row: start from an empty log.
    ActionLog.delete_all
  end

  teardown do
    Rails.cache.clear
  end

  test "admin can view action logs and expandable rows" do
    slot = Slot.create!(
      position: positions(:mentor_lead),
      begins: Time.zone.local(2026, 4, 9, 9, 0, 0),
      ends: Time.zone.local(2026, 4, 9, 11, 0, 0),
      max: 10
    )
    # The slot's own slot-create row would add a second Slot and Position line.
    ActionLog.where(event: "slot-create").delete_all

    row = ActionLog.create!(
      event: "auth-login",
      person: @actor,
      target_person: @target,
      ip: "127.0.0.1",
      user_agent: "Mozilla/5.0 (Macintosh; Intel Mac OS X) AppleWebKit/537.36 Chrome/123.0 Safari/537.36",
      message: "A" * 80,
      data: {
        "team_id" => teams(:mentor_cadre).id,
        "position_id" => positions(:mentor_lead).id,
        "slot_id" => slot.id
      },
      created_at: Time.zone.local(2026, 4, 9, 8, 30, 15)
    )

    sign_in_as(@admin)

    get admin_action_logs_path

    assert_response :success
    assert_select "h1", text: /Action Logs/
    assert_select "label", text: /Starts At/
    assert_select "label", text: /Ends At/
    assert_select "tr#action-log-detail-#{row.id}.hidden", count: 1
    assert_select "a[href=?]", person_path(@actor), text: @actor.callsign
    assert_select "a[href=?]", person_path(@target), text: @target.callsign
    assert_select "button[data-controller='toggle'][data-toggle-dom-id-value=?]", "action-log-detail-#{row.id}", count: 1
    assert_select "button[data-controller='toggle'][data-toggle-dom-id-value=?] .fa-chevron-down", "action-log-detail-#{row.id}", count: 1
    assert_select ".action-log-inline-metadata", text: /Slot:\s+#\d+ · Mentor Lead/, count: 1
    assert_select ".action-log-inline-metadata", text: /Position:\s+#\d+ · Mentor Lead/, count: 1
    assert_select ".action-log-inline-metadata", text: /Team:\s+#\d+ · Mentor Cadre/, count: 1
    assert_select "[data-controller='read-more']", count: 1
    assert_select "dt", text: /IP address/
    assert_select "dt", text: /User agent/
    assert_select "tr#action-log-detail-#{row.id}", text: /\bSlots\b/, count: 0
    assert_select "tr#action-log-detail-#{row.id}", text: /\bPositions\b/, count: 0
    assert_select "tr#action-log-detail-#{row.id}", text: /\bTeams\b/, count: 0
  end

  # The header is stored as it arrived, and no account is needed to store one:
  # RequestLogger writes this row for a signed-out view of the login page.
  test "a user agent holding markup is shown as text" do
    user_agent = "Mozilla/5.0 (Macintosh) Chrome/123.0 <script>alert(1)</script><img src=x onerror=alert(2)>"
    row = ActionLog.create!(event: "page-visit", message: "/", user_agent:)

    sign_in_as(@admin)

    get admin_action_logs_path

    assert_response :success
    assert_select "tr#action-log-detail-#{row.id} dl" do
      assert_select "script", count: 0
      assert_select "[onerror]", count: 0
      assert_select "dd", text: user_agent, count: 1
      assert_select "dd", text: "Chrome • 123.0 • macOS", count: 1
    end
  end

  test "non-admin is denied" do
    sign_in_as(@non_admin)

    get admin_action_logs_path

    assert_redirected_to me_root_path
  end

  test "unknown callsign returns empty results without querying" do
    sign_in_as(@admin)

    get admin_action_logs_path, params: {
      filter: {
        person_callsign: "UnknownCallsign"
      }
    }

    assert_response :success
    assert_select "body", text: /No Action Log entries matched the current filters/
  end

  test "filter params persist in pager links" do
    55.times do |idx|
      ActionLog.create!(
        event: "auth-login",
        person: @actor,
        target_person: @target,
        message: "persist me",
        data: {},
        created_at: Time.zone.local(2026, 4, 9, 8, 0, idx)
      )
    end

    sign_in_as(@admin)

    get admin_action_logs_path, params: {
      filter: {
        person_callsign: @actor.callsign,
        event_filters: ["auth-login"],
        message: "persist me"
      }
    }

    assert_response :success
    assert_select "a[href*='filter%5Bperson_callsign%5D=#{CGI.escape(@actor.callsign)}'][href*='filter%5Bevent_filters%5D%5B%5D=auth-login'][href*='filter%5Bmessage%5D=persist+me'][href*='filter%5Bpage%5D=2']",
                  text: /Next Page/
  end

  test "the category checkboxes are named so the search actually receives them" do
    sign_in_as(@admin)

    get admin_action_logs_path

    assert_response :success
    assert_select "input[type=checkbox][name=?][value=?]", "filter[event_filters][]", "auth-login"
  end

  test "event checkboxes and event name are combined as an or query" do
    ActionLog.create!(
      event: "auth-login",
      person: @actor,
      target_person: @target,
      message: "login event",
      data: {},
      created_at: Time.zone.local(2026, 4, 9, 8, 0, 0)
    )
    ActionLog.create!(
      event: "custom-action",
      person: @actor,
      target_person: @target,
      message: "custom event",
      data: {},
      created_at: Time.zone.local(2026, 4, 9, 8, 1, 0)
    )

    sign_in_as(@admin)

    get admin_action_logs_path, params: {
      filter: {
        event_filters: ["auth-login"],
        event_name: "custom-action"
      }
    }

    assert_response :success
    assert_select "body", text: /login event/
    assert_select "body", text: /custom event/
  end

  # A team's deletion is written as team-delete; nothing writes client-route.
  test "Team Updates finds a deleted team, and no filter offers Client Routing" do
    ActionLog.create!(event: "team-delete", person: @actor, message: "team gone", data: {},
                      created_at: Time.zone.local(2026, 4, 9, 8, 0, 0))
    sign_in_as(@admin)

    get admin_action_logs_path, params: {
      filter: { event_filters: [ActionLogFilterForm::EVENT_FILTER_OPTIONS.to_h.fetch("Team Updates")] }
    }

    assert_select "body", text: /team gone/
    assert_select "input[type=checkbox][value=client-route]", 0
  end

  # Time.zone.parse reads "26" as the 26th of this month. A time that names no
  # whole date must narrow nothing, and draw no chip claiming it did.
  test "a partial date narrows nothing and draws no chip" do
    ActionLog.create!(event: "auth-login", person: @actor, target_person: @target, message: "an old login",
                      data: {}, created_at: Time.zone.local(2020, 1, 1, 8, 0, 0))

    sign_in_as(@admin)

    get admin_action_logs_path, params: { filter: { start_time: "26" } }

    assert_response :success
    assert_select "body", text: /an old login/
    assert_select "a[aria-label^='Remove filter: From']", 0
  end

  test "a non-hash filter param is ignored rather than raising" do
    sign_in_as(@admin)

    get admin_action_logs_path, params: { filter: "x" }
    assert_response :success

    get admin_action_logs_path, params: { filter: ["a", "b"] }
    assert_response :success

    get "#{admin_action_logs_path}?filter"
    assert_response :success
  end

  test "the index offers the Search and Live modes" do
    sign_in_as(@admin)

    get admin_action_logs_path

    assert_response :success
    # The showing mode says so in its name, and both buttons opt out of the
    # page's active-links controller, which would mark both current.
    assert_select "a[href=?][data-active-ignore]", admin_action_logs_path, text: /Search\s*\(current view\)/
    assert_select "a[href=?][data-active-ignore]", admin_action_logs_path(mode: "live"), text: "Live"
  end

  test "live mode opens on the newest rows, page visits among them, with lazy detail rows and the feed's template" do
    sign_in_as(@admin)
    older = ActionLog.create!(event: "auth-login", person: @actor, message: "", ip: "10.0.0.1",
                              user_agent: "SecretLiveAgent/1.0", data: { "secret" => "not-inlined" })
    visit = ActionLog.create!(event: "page-visit", person: @actor, message: "me/dashboard")
    newest = ActionLog.create!(event: "person-update", person: @actor, target_person: @target, message: "")

    get admin_action_logs_path(mode: "live")

    assert_response :success
    assert_select "[data-controller=live-log][data-live-log-cap-value=?][data-live-log-lookback-value=?]",
                  Admin::ActionLogsHelper::ACTION_LOG_LIVE_CAP.to_s, LiveLogChannel::LOOKBACK.to_s do
      # The stream source waits in a template until the tab is showing.
      assert_select "template[data-live-log-target=source] turbo-cable-stream-source[channel=ActionLogLiveChannel]"
      assert_select "tbody#action-log-live-rows[data-live-log-target=rows]" do
        assert_select "tr#action-log-live-#{newest.id} a[href=?]", person_path(@target), text: @target.callsign
        assert_select "tr#action-log-live-#{visit.id}", text: %r{me/dashboard}
        [newest, visit, older].each do |row|
          assert_select "tr#action-log-live-#{row.id} button[data-controller='toggle'][data-toggle-dom-id-value=?]",
                        "action-log-detail-#{row.id}", count: 1
          assert_select "tr#action-log-detail-#{row.id}.table-detail-row.hidden turbo-frame#action-log-detail-frame-#{row.id}[loading=lazy][src=?]",
                        admin_action_log_path(row), count: 1
        end
      end
      assert_select "[data-live-log-target=table]:not([hidden])"
      assert_select "[data-live-log-target=empty][hidden]"
      assert_select "[data-live-log-target=stalled][hidden]", text: /Live updates have stopped/
    end
    # Newest first, the page visit in its place between the other two.
    ids = css_select("tbody#action-log-live-rows tr:not(.table-detail-row)").map { |row| row["id"] }
    assert_equal [newest, visit, older].map { |row| "action-log-live-#{row.id}" }, ids
    # Full detail payloads stay out of the live feed until expanded.
    assert_no_match(/SecretLiveAgent/, response.body)
    assert_no_match(/not-inlined/, response.body)
    assert_select "meta[name=turbo-cache-control][content=no-cache]"
    assert_select "a[href=?]", admin_action_logs_path(mode: "live"), text: /Live\s*\(current view\)/
    assert_select "a[href=?][aria-current]", admin_action_logs_path(mode: "live"), false
    assert_select "#action-log-filters", false
  end

  test "live mode with nothing recorded shows the empty state" do
    sign_in_as(@admin)

    get admin_action_logs_path(mode: "live")

    assert_response :success
    assert_select "[data-live-log-target=empty]:not([hidden])", text: /No Action Log entries have been recorded yet/
    assert_select "[data-live-log-target=table][hidden]"
  end

  test "show renders metadata, related records, pretty data, and roles inside the detail turbo frame" do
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
      message: "Updated permissions",
      data: {
        "team_id" => teams(:mentor_cadre).id,
        "position_id" => positions(:mentor_lead).id,
        "slot_id" => slot.id,
        "role_ids" => [Role::ADMIN]
      },
      created_at: Time.zone.local(2026, 4, 9, 8, 30, 15)
    )

    sign_in_as(@admin)

    get admin_action_log_path(row), headers: { "Turbo-Frame" => "action-log-detail-frame-#{row.id}" }

    assert_response :success
    assert_select "turbo-frame#action-log-detail-frame-#{row.id}" do
      assert_select "dt", text: /IP address/
      assert_select "dd", text: "127.0.0.1"
      assert_select "dd", text: "Chrome • 123.0 • macOS"
      assert_select "div", text: /Related Records/
      assert_select "div", text: /Slot:\s+##{slot.id} · Mentor Lead/
      assert_select "div", text: /Position:\s+##{positions(:mentor_lead).id} · Mentor Lead/
      assert_select "div", text: /Team:\s+##{teams(:mentor_cadre).id} · Mentor Cadre/
      assert_select "pre", text: /"slot_id": #{slot.id}/
      assert_select "div", text: "Role ##{Role::ADMIN} · Admin"
    end
  end

  test "show escapes markup inside a stored user agent" do
    user_agent = "Mozilla/5.0 (Macintosh) Chrome/123.0 <script>alert(1)</script><img src=x onerror=alert(2)>"
    row = ActionLog.create!(event: "page-visit", message: "/", user_agent:)

    sign_in_as(@admin)

    get admin_action_log_path(row), headers: { "Turbo-Frame" => "action-log-detail-frame-#{row.id}" }

    assert_response :success
    assert_select "turbo-frame#action-log-detail-frame-#{row.id} dl" do
      assert_select "script", count: 0
      assert_select "[onerror]", count: 0
      assert_select "dd", text: user_agent, count: 1
      assert_select "dd", text: "Chrome • 123.0 • macOS", count: 1
    end
  end

  test "show handles an expired entry inside a turbo frame and 404s for direct or invalid ids" do
    sign_in_as(@admin)

    get admin_action_log_path(999_999_999), headers: { "Turbo-Frame" => "action-log-detail-frame-999999999" }

    assert_response :success
    assert_select "turbo-frame#action-log-detail-frame-999999999 .empty-state",
                  text: /This Action Log entry is no longer available\./

    get admin_action_log_path(999_999_999)
    assert_response :not_found

    # A frame's fragment only: an entry that exists is not a page either.
    get admin_action_log_path(ActionLog.create!(event: "auth-login", person: @actor, message: ""))
    assert_response :not_found

    get admin_action_log_path("not-a-number"), headers: { "Turbo-Frame" => "action-log-detail-frame-x" }
    assert_response :not_found
  end

  test "non-admin is denied show" do
    row = ActionLog.create!(event: "auth-login", person: @actor, message: "")
    sign_in_as(@non_admin)

    get admin_action_log_path(row)

    assert_redirected_to me_root_path
  end

  test "an absurd page number is clamped instead of overflowing the query" do
    sign_in_as(@admin)

    get admin_action_logs_path, params: { filter: { page: "99999999999999999999" } }

    assert_response :success
  end
end
