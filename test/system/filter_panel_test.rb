# frozen_string_literal: true

require "application_system_test_case"

# The filter bar's slide-out in a real browser, on Action Logs: its form has the
# calendar fields and a checkbox grid.
class FilterPanelTest < ApplicationSystemTestCase
  include TimesheetAdminTestHelper # ensure_role / grant_role

  PANEL = "dialog#action-log-filters-panel"
  CALENDAR = "[data-vc='calendar']:not([data-vc-calendar-hidden])"

  setup do
    admin = person(:auditor_ranger)
    ensure_role(Role::ADMIN, "Admin")
    grant_role(admin, Role::ADMIN)
    sign_in(admin)
    visit admin_action_logs_path
  end

  test "the button opens the panel, Escape and Close shut it, and it opens again" do
    assert_no_selector "#{PANEL}[open]"

    open_panel
    send_keys :escape
    assert_no_selector "#{PANEL}[open]"
    assert_equal "action-log-filters-panel", evaluate_script("document.activeElement.getAttribute('aria-controls')")

    open_panel
    within(PANEL) { click_on "Close modal" }
    assert_no_selector "#{PANEL}[open]"
    open_panel
  end

  test "applying a filter lands on the filtered page with the panel shut, and Back does not reopen it" do
    open_panel
    within PANEL do
      fill_in "Message", with: "granted"
      click_on "Search"
    end

    assert_selector "a[aria-label^='Remove filter:']", text: "granted"
    assert_no_selector "#{PANEL}[open]"

    go_back
    assert_no_selector "a[aria-label^='Remove filter:']"
    assert_no_selector "#{PANEL}[open]"
    open_panel
  end

  test "a date can be picked in the panel" do
    open_panel
    open_calendar
    within PANEL do
      # Looked for inside the panel: left in <body>, the calendar opens under it, inert.
      find("#{CALENDAR} [data-vc-date-month='current'] button", text: "15", exact_text: true).click
      find("[data-vc-close]").click
      assert_no_selector CALENDAR
      assert_match(/\A\d{4}-\d{2}-15/, find_field("Starts At").value)
    end
    assert_selector "#{PANEL}[open]"
  end

  test "Escape puts an open calendar away and leaves the panel open, and a second one shuts the panel" do
    open_panel
    open_calendar
    send_keys :escape
    assert_no_selector CALENDAR
    assert_selector "#{PANEL}[open]"

    send_keys :escape
    assert_no_selector "#{PANEL}[open]"
  end

  test "a calendar put away gives focus back to its field and takes none" do
    open_panel
    open_calendar
    execute_script("document.querySelector(\"#{CALENDAR} [data-vc-date] button\").focus()")
    send_keys :escape
    assert_no_selector CALENDAR
    assert_equal find_field("Starts At")["id"], evaluate_script("document.activeElement.id")

    # The library opens the calendar a tick after its field takes focus.
    evaluate_async_script("setTimeout(arguments[0], 50)")
    assert_no_selector CALENDAR
    focusable = evaluate_script(<<~JS)
      [...document.querySelectorAll("#{PANEL} [data-vc='calendar'] button")].filter((button) => {
        button.focus()
        return document.activeElement === button
      }).length
    JS
    assert_equal 0, focusable
  end

  test "a row of fields stacks in the panel however wide the screen is" do
    open_panel
    # Both read at once: the panel is still sliding in.
    user, target = evaluate_script(<<~JS)
      [...document.querySelectorAll("#{PANEL} .form-row:first-child input")].map((field) => field.getBoundingClientRect().toJSON())
    JS
    assert_equal user["x"], target["x"]
    assert_operator target["y"], :>, user["y"]
  end

  private

  # Controllers load lazily, and a click before one connects does nothing.
  def open_panel
    wait_for_controller "dialog", "#action-log-filters"
    click_on "Filters"
    assert_selector "#{PANEL}[open]"
  end

  def open_calendar
    wait_for_controller "vanilla-calendar", "#{PANEL} [data-controller~='vanilla-calendar']"
    find_field("Starts At").click
    assert_selector CALENDAR
  end
end
