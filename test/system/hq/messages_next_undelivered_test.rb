# frozen_string_literal: true

require "application_system_test_case"

# Next Undelivered in the HQ window: the operator hands over a person's
# undelivered messages one after another, and looking never marks one read or
# delivered. At the window's width the next thread loads into the pane like a
# row's link, and the list's mark follows it; with none left the button leads
# back to the list. Also covers pane placement on tablet/desktop, shared-display
# zoom, and select mode across a shell banner refresh.
class Hq::MessagesNextUndeliveredTest < ApplicationSystemTestCase
  include TimesheetAdminTestHelper # ensure_role / grant_role
  include EmailSuppressionTestHelper

  REVIEW_PANE = "[data-controller~=review-pane]"

  setup do
    @operator = person(:ranger_with_custom_gender)
    @ranger = person(:active_ranger)
    ensure_role(Role::SHIFT_MANAGEMENT, "Shift Management")
    grant_role(@operator, Role::SHIFT_MANAGEMENT)
    # The HQ shell's training lookup falls back to this position.
    Position.find_or_create_by!(id: Position::TRAINING) do |position|
      position.title = "In-Person Training"
      position.type = Position::TYPE_TRAINING
      position.active = true
    end

    @newest = deliver("Lost radio", 1.minute.ago)
    @older = deliver("Camp tour", 1.hour.ago)
  end

  teardown do
    Current.reset
  end

  test "Next Undelivered loads the next undelivered thread into the pane, round to the first, then back to the list" do
    sign_in(@operator)
    visit hq_message_path(@ranger, @newest)
    # The shell warns once per person that the operator is on no shift.
    within("dialog[open]") { click_on "Close" }
    wait_for_controller "review-pane", REVIEW_PANE
    assert_selector "turbo-frame#messages-pane:not([disabled])", visible: :all
    # A page visit replaces <body>, which drops this; a frame visit keeps it.
    page.execute_script("document.querySelector('#{REVIEW_PANE}').dataset.kept = 'yes'")
    assert_selector "#messages-unread-count", text: "2"

    next_undelivered

    assert_selector "aside.review-pane [data-review-id='#{@older.id}']", text: "Camp tour"
    assert_selector "#{REVIEW_PANE}[data-kept=yes]"
    assert_selector "a.review-line[data-review-id='#{@older.id}'][aria-current=true]"
    assert_current_path hq_message_path(@ranger, @older, folder: PersonMessage::FOLDER_INBOX)

    # Handed over and marked delivered, the next is the one before it; read state is untouched.
    click_on "Mark As Delivered"
    assert_selector "#messages-panel-header", text: "Unmark As Delivered"
    assert_selector "#messages-panel-header", text: /Delivered .* by #{Regexp.escape(@operator.callsign)}/
    assert_selector "#messages-unread-count", text: "1"
    assert_nil @older.reload.member(@ranger.id).last_read_message_id

    next_undelivered
    assert_selector "aside.review-pane [data-review-id='#{@newest.id}']", text: "Lost radio"

    click_on "Mark As Delivered"
    assert_selector "#messages-panel-header", text: "Unmark As Delivered"
    assert_selector "#messages-panel-header", text: /Delivered .* by #{Regexp.escape(@operator.callsign)}/
    assert_selector "#messages-unread-count[hidden]", visible: :hidden
    assert_nil @newest.reload.member(@ranger.id).last_read_message_id

    # Unmarking brings back the Undelivered chip and the tab count without touching read state.
    click_on "Unmark As Delivered"
    assert_selector "#messages-panel-header", text: "Mark As Delivered"
    assert_no_selector "#messages-panel-header", text: /Delivered .* by/
    assert_selector "#messages-thread article[data-unread] .badge", text: "Undelivered"
    assert_selector "a.review-line[data-review-id='#{@newest.id}'] .badge", text: "Undelivered"
    assert_selector "#messages-unread-count", text: "1"

    click_on "Mark As Delivered"
    assert_selector "#messages-panel-header", text: "Unmark As Delivered"
    assert_selector "#messages-unread-count[hidden]", visible: :hidden
    click_on "Back to Messages"
    assert_current_path hq_messages_path(@ranger, folder: PersonMessage::FOLDER_INBOX)
    assert_text "Open a conversation to read it here."
  end

  test "the Select bar marks two conversations delivered at once without marking them read" do
    column = "[data-controller~=message-select]"
    sign_in(@operator)
    page.current_window.resize_to(1440, 1000)
    visit hq_messages_path(@ranger)
    within("dialog[open]") { click_on "Close" }
    wait_for_controller "message-select", column
    wait_for_controller "checkbox-select-all", column
    assert_selector "#messages-unread-count", text: "2"

    click_on "Select", exact: true
    find("#conversation_person_message_#{@newest.id}").click
    find("#conversation_person_message_#{@older.id}").click
    assert_text "2 selected"
    click_on "Mark As Delivered"

    assert_text "2 conversations marked as delivered."
    assert_selector "#messages-unread-count[hidden]", visible: :hidden
    assert_no_selector "#{column} .badge", text: "Undelivered"
    [@newest, @older].each do |thread|
      assert thread.reload.thread_delivered?(@ranger.id)
      assert_nil thread.member(@ranger.id).last_read_message_id
    end
  end

  # Review finding 15: beside the summary column the list was 308px (19.2rem)
  # at the window tablet's landscape 1180, and 245px at 1024.
  test "where the list would be under 20rem the pane drops under it, and beside it from there" do
    sign_in(@operator)
    { 1180 => true, 1440 => false }.each do |width, stacked|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width:, height: 900, deviceScaleFactor: 1,
                                                                             mobile: false)
      visit hq_messages_path(@ranger)
      within("dialog[open]") { click_on "Close" } if page.has_css?("dialog[open]", wait: 2)
      wait_for_controller "review-pane", REVIEW_PANE
      columns = page.evaluate_script(<<~JS)
        (() => {
          const list = document.querySelector("[data-review-pane-target=list]").getBoundingClientRect()
          const pane = document.querySelector("[data-review-pane-target=pane]").getBoundingClientRect()
          return {listRem: list.width / parseFloat(getComputedStyle(document.documentElement).fontSize),
                  under: pane.top >= list.bottom}
        })()
      JS

      assert_equal stacked, columns["under"], "at #{width}px"
      assert_operator columns["listRem"], :>=, 20, "at #{width}px"
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  # The HQ check: under the list a row's thread opened below the fold, with
  # nothing to say it had; only a search's hit scrolled there. Beside the list
  # the pane is on screen already, and a row's click moves nothing.
  test "a row's thread is brought on screen where the pane sits under the list, and nothing moves beside it" do
    20.times { |n| deliver("Thread #{n}", (n + 2).hours.ago) }
    sign_in(@operator)
    { 1180 => true, 1440 => false }.each do |width, stacked|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width:, height: 820, deviceScaleFactor: 1,
                                                                             mobile: false)
      visit hq_messages_path(@ranger)
      within("dialog[open]") { click_on "Close" } if page.has_css?("dialog[open]", wait: 2)
      wait_for_controller "review-pane", REVIEW_PANE
      assert_selector "turbo-frame#messages-pane:not([disabled])", visible: :all
      before = page.evaluate_script("document.querySelector('.drawer-content').scrollTop")

      # The list's first row, on screen: the driver scrolls to a row it clicks.
      row = first("a.review-line")
      id = row["data-review-id"]
      row.click
      assert_selector "aside.review-pane [data-review-id='#{id}']"
      pane = page.evaluate_script(<<~JS)
        (() => {
          const rect = document.querySelector("aside.review-pane").getBoundingClientRect()
          return {top: rect.top, bottom: rect.bottom, screen: window.innerHeight,
                  scroll: document.querySelector(".drawer-content").scrollTop}
        })()
      JS

      if stacked
        assert_operator pane["top"], :>=, 0, "at #{width}px the pane went above the screen"
        assert_operator pane["bottom"], :<=, pane["screen"], "at #{width}px the thread opened below the fold"
      else
        assert_equal before, pane["scroll"], "at #{width}px a row's click moved the page"
      end
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  # A thread's address loaded whole -- a reload -- under the list: the list
  # loads after the page, and pushed the thread below the fold as it arrived, so
  # the pane comes back on screen, as for a row's click. Beside the pane the open
  # row comes into view. Back restores the page Turbo kept, list and all, but not
  # how far it was scrolled (the layout scrolls an inner element), and the same
  # comes into view. The thread is made first, so it sorts below the twenty after it.
  test "a thread loaded whole or brought back ends on screen under the list, and beside it its row does" do
    bottom = deliver("Bottom thread", 3.days.ago)
    20.times { |n| deliver("Thread #{n}", (n + 2).hours.ago) }
    sign_in(@operator)
    { 1180 => true, 1440 => false }.each do |width, stacked|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width:, height: 820, deviceScaleFactor: 1,
                                                                             mobile: false)
      visit hq_message_path(@ranger, bottom)
      within("dialog[open]") { click_on "Close" } if page.has_css?("dialog[open]", wait: 2)
      row = "a.review-line[aria-current=true][data-review-id='#{bottom.id}']"
      assert_selector row
      shown = stacked ? "aside.review-pane" : row
      assert_on_screen shown, "at #{width}px #{stacked ? "the thread" : "its row"} stayed off screen"

      # The mark is in the page Turbo keeps as it leaves, and in no page it fetches.
      page.execute_script("document.body.dataset.kept = 'true'; Turbo.visit(#{hq_messages_path(@ranger).to_json})")
      assert_current_path hq_messages_path(@ranger), ignore_query: true
      page.go_back
      assert_selector "body[data-kept] #{row}"
      assert_on_screen shown, "at #{width}px #{stacked ? "the thread" : "its row"} stayed off screen after Back"
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  # The HQ check: the pane's cap, the screen less the navbar and its offsets,
  # was drawn 15% taller at the shared display's zoom, so a long thread's pane
  # ran past the bottom of the screen while the list beside it scrolled on.
  test "at the shared display's zoom a long thread's pane ends on the screen" do
    20.times { |n| deliver("Thread #{n}", (n + 2).hours.ago) }
    long = deliver("Long thread", 1.day.ago, body: (1..80).map { |n| "Line #{n}" }.join("\n"))
    sign_in(@operator)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 1920, height: 1080, deviceScaleFactor: 1,
                                                                           mobile: false)
    visit hq_message_path(@ranger, long)
    within("dialog[open]") { click_on "Close" } if page.has_css?("dialog[open]", wait: 2)
    wait_for_controller "review-pane", REVIEW_PANE

    # Halfway down the list, where the pane is stuck at the top of the screen.
    pane = page.evaluate_script(<<~JS)
      (() => {
        const drawer = document.querySelector(".drawer-content")
        drawer.scrollTop = drawer.scrollHeight / 2
        const pane = document.querySelector("aside.review-pane")
        return {zoom: getComputedStyle(document.querySelector(".hq-shell")).zoom,
                capped: pane.scrollHeight > pane.clientHeight,
                bottom: pane.getBoundingClientRect().bottom, screen: window.innerHeight}
      })()
    JS

    assert_equal "1.15", pane["zoom"]
    assert pane["capped"], "the thread must outgrow the pane, or this proves nothing"
    assert_operator pane["bottom"], :<=, pane["screen"]
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  # The banner goes, so the morph makes the list's column anew and moves the old
  # rows into it, ticked and inert; on /me the column itself is morphed
  # (test/system/me/message_selection_test.rb).
  test "clearing the bounce report while selecting ends the mode, and the rows open again" do
    ensure_role(Role::TECH_NINJA, "Tech Ninja")
    grant_role(@operator, Role::TECH_NINJA)
    suppress_email(@ranger.email)
    column = "[data-controller~=message-select]"
    sign_in(@operator)
    page.current_window.resize_to(1440, 1000)
    visit hq_message_path(@ranger, @newest)
    within("dialog[open]") { click_on "Close" }
    wait_for_controller "message-select", column
    wait_for_controller "checkbox-select-all", column
    assert_selector "#{column} li", count: 2
    click_on "Select", exact: true
    find("#conversation_person_message_#{@older.id}").click
    assert_text "1 selected"

    click_on "Clear Bounce Report"
    within("dialog[open]") { click_on "Clear Bounce Report" }

    assert_no_selector "#email-suppression-banner"
    assert_selector "[role=tablist]"
    assert_no_selector "#{column} [inert]"
    assert_no_selector "#{column} li :checked", visible: :all
    find("a.review-line[data-review-id='#{@older.id}']").click
    assert_selector "aside.review-pane [data-review-id='#{@older.id}']"
  end

  private

  # Presses Next Undelivered and waits out the whole visit, not just the pane:
  # Turbo finishes a frame load that advances the address with a page visit of
  # its own (turbo:load), and starting that one cancels a visit begun before it.
  # Back to Messages is in the pane as soon as it loads, so a test can press it
  # in time to be cancelled, and stay on the thread. No operator is that quick.
  def next_undelivered
    page.execute_script(<<~JS)
      delete document.documentElement.dataset.paneVisited
      document.addEventListener("turbo:load", () => { document.documentElement.dataset.paneVisited = "true" }, {once: true})
    JS
    click_on "Next Undelivered"
    assert_selector "html[data-pane-visited]", visible: :all
  end

  # Within a pixel: scrollIntoView lands on a whole pixel, the rows on fractions of one.
  def assert_on_screen(selector, message)
    assert_eventually(message) do
      page.evaluate_script(<<~JS)
        (() => {
          const {top, bottom} = document.querySelector(#{selector.to_json}).getBoundingClientRect()
          return top >= document.querySelector(".drawer-content").getBoundingClientRect().top - 1 &&
            bottom <= window.innerHeight + 1
        })()
      JS
    end
  end

  def deliver(subject, created_at, body: "#{subject}?")
    PersonMessage.create!(person: @ranger, sender_person: person(:retired_ranger), creator_person: person(:retired_ranger),
                          sender_type: PersonMessage::SENDER_TYPE_PERSON, subject:, body:, created_at:)
  end
end
