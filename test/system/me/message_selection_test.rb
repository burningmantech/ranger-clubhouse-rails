# frozen_string_literal: true

require "application_system_test_case"

# Select mode on the mailbox's list (message_select_controller): only a browser
# shows that a tap on a row ticks it and opens nothing, which on /me would mark
# it read, and what becomes of the ticks as the list changes under them.
class Me::MessageSelectionTest < ApplicationSystemTestCase
  COLUMN = "[data-controller~=message-select]"
  TICKED = "#{COLUMN} li input[type=checkbox]:checked"

  setup do
    @owner = person(:active_ranger)
    @sender = person(:ranger_with_custom_gender)
    @swap, @tour, @radio = ["Shift swap", "Camp tour", "Lost radio"].map { |subject| deliver(subject) }
    sign_in(@owner)
  end

  teardown do
    Current.reset
  end

  test "Select turns a tap on a row into a tick, and an action marks the ticked rows and ends it" do
    open_mailbox
    assert_no_selector "#{COLUMN} li input[type=checkbox]"

    click_on "Select", exact: true
    assert_no_selector "[role=tablist]"
    assert_button "Mark Read", disabled: true
    assert_equal "select_all", page.evaluate_script("document.activeElement.id")

    tap_row(@swap)
    tap_row(@tour)
    assert_text "2 selected"
    assert_selector TICKED, count: 2
    assert_current_path me_messages_path
    assert_not @swap.reload.thread_read?(@owner.id), "a tap while selecting opens nothing"

    click_on "Mark Read"
    assert_text "2 conversations marked as read."
    assert_selector "[role=tablist]"
    assert_no_selector "#{COLUMN} li input[type=checkbox]"
    assert_selector "#navbar-messages a[aria-label='1 unread message']"
    assert_equal [@radio.id], PersonMessage.retrieve_for_person(@owner.id, PersonMessage::FOLDER_UNREAD).map(&:id)
    assert_equal "Select conversations", page.evaluate_script("document.activeElement.ariaLabel")

    # Off again, a row opens as before.
    find(row(@swap)).click
    assert_selector "aside.review-pane [data-review-id='#{@swap.id}']"
  end

  test "Select all archives the folder, and Archived moves it back" do
    open_mailbox
    click_on "Select", exact: true
    check "Select all"
    assert_text "3 selected"
    click_on "Archive"
    assert_text "3 conversations archived."
    assert_text "No messages in this folder."
    assert_button "Select", exact: true, disabled: true

    find("#messages-folder-selector [role=tab]", text: "Archived").click
    assert_selector row(@swap)
    click_on "Select", exact: true
    tap_row(@swap)
    click_on "Move to Inbox"
    assert_text "1 conversation moved to inbox."
    assert_no_selector row(@swap)
    assert_not @swap.reload.archived?(@owner.id)
  end

  test "Cancel and a search both drop the ticks" do
    open_mailbox
    click_on "Select", exact: true
    tap_row(@swap)
    click_on "Cancel"
    assert_selector "[role=tablist]"
    assert_equal "Select conversations", page.evaluate_script("document.activeElement.ariaLabel")
    click_on "Select", exact: true
    assert_text "0 selected"

    tap_row(@swap)
    # The search's frame makes a page visit of its own once it has drawn, which
    # would cancel Clear Search's: wait for its turbo:load.
    page.execute_script(<<~JS)
      document.addEventListener("turbo:load", () => (document.body.dataset.searched = "yes"), {once: true})
    JS
    fill_in "Search messages", with: "ZZ"
    find_field("Search messages").send_keys(:enter)
    assert_text "No conversations match “ZZ”"
    assert_no_button "Cancel"
    assert_selector "body[data-searched=yes]"
    click_on "Clear Search"
    assert_selector "[role=tablist]"
    assert_no_selector TICKED, visible: :all
  end

  test "an action the network drops keeps the ticks, and can be pressed again" do
    open_mailbox
    click_on "Select", exact: true
    tap_row(@swap)

    offline(true)
    click_on "Archive"
    assert_button "Archive", disabled: false
    assert_selector TICKED, count: 1
    offline(false)
    click_on "Archive"
    assert_text "1 conversation archived."
    assert @swap.reload.archived?(@owner.id)
  ensure
    offline(false)
  end

  # A checkbox in a form presses its first button on Enter, which is Mark Read.
  test "Enter on a ticked row presses nothing" do
    open_mailbox
    click_on "Select", exact: true
    tap_row(@swap)

    # The browser submits as the key goes down, before send_keys returns.
    page.execute_script("document.addEventListener('submit', () => (document.body.dataset.sent = 'yes'), true)")
    find("#select_person_message_#{@swap.id}").send_keys(:enter)
    find("#select_person_message_#{@swap.id}").send_keys(%i[shift enter])
    assert_no_selector "body[data-sent]"
    assert_selector TICKED, count: 1

    click_on "Archive"
    assert_text "1 conversation archived."
    assert_not @swap.reload.thread_read?(@owner.id)
  end

  # Turbo morphs a visit back to the same address, as the HQ window's Clear
  # Bounce Report makes: the server's column knows nothing of the mode.
  test "a page refresh ends the mode, and the rows open again" do
    open_mailbox
    click_on "Select", exact: true
    tap_row(@swap)

    page.execute_script(<<~JS)
      document.addEventListener("turbo:render", ({detail}) => (document.body.dataset.rendered = detail.renderMethod), {once: true})
      Turbo.visit(window.location.href, {action: "replace"})
    JS
    assert_selector "body[data-rendered=morph]"
    assert_selector "[role=tablist]"
    assert_no_selector TICKED, visible: :all
    assert_no_selector "#{COLUMN} [inert]"

    find(row(@swap)).click
    assert_selector "aside.review-pane [data-review-id='#{@swap.id}']"
  end

  # The reply's broadcast draws the row with no tick and a live link.
  test "a reply that lands while selecting leaves the tick, and the row still opens nothing" do
    open_mailbox
    list = Turbo::StreamsChannel.signed_stream_name([@owner, :messages, "me"])
    assert_selector "turbo-cable-stream-source[connected][signed-stream-name='#{list}']", visible: :all
    click_on "Select", exact: true
    tap_row(@swap)

    reply = deliver("Shift swap", reply_to: @swap)

    assert_selector "#{row(@swap)} .badge", text: "New Reply"
    assert_selector TICKED, count: 1
    assert_selector "#{row(@swap)}[inert]"

    # The row shows the reply now, so the tick speaks for it too.
    click_on "Mark Read"
    assert_text "1 conversation marked as read."
    assert reply.reload.read?(@owner.id)
  end

  private

  def open_mailbox
    visit me_messages_path
    wait_for_controller "message-select", COLUMN
    wait_for_controller "checkbox-select-all", COLUMN
    wait_for_controller "review-pane", "[data-controller~=review-pane]"
  end

  # Where a finger lands: the middle of the row, whatever is on top there.
  def tap_row(message)
    find("#conversation_person_message_#{message.id}").click
  end

  def row(message) = "a.review-line[data-review-id='#{message.id}']"

  def deliver(subject, reply_to: nil)
    PersonMessage.create!(person: @owner, sender_person: @sender, creator_person: @sender, reply_to:,
                          sender_type: PersonMessage::SENDER_TYPE_PERSON, subject:, body: "Body")
  end
end
