# frozen_string_literal: true

require "application_system_test_case"

# Exercises the /me/tickets Task Rail claim page, /me/tickets/lsd, and
# /me/tickets/summary at desktop (1280) and phone (375) widths: in-place Turbo
# morphs without page jumps, focus retention on pressed choice cards, focus
# moving to #ticket-question on step changes, the unsaved-changes prompt on
# typed SO SAP names, and completing both Ranger and LSD orders to the saved
# summary.
class Me::TicketsTest < ApplicationSystemTestCase
  setup do
    travel_to Time.zone.local(Current.year, 7, 1, 12, 0, 0)
    @ranger = person(:active_ranger)

    # Start from a clean, rule-valid package: one SPT, SP VP, SAP, and provisions.
    AccessDocument.where(person: @ranger).delete_all
    @spt = AccessDocument.create!(
      person: @ranger,
      type: AccessDocument::SPT,
      status: AccessDocument::QUALIFIED,
      delivery_method: AccessDocument::DELIVERY_NONE,
      source_year: Current.year,
      expiry_date: Date.new(Current.year + 3, 9, 15)
    )
    @vp = AccessDocument.create!(
      person: @ranger,
      type: AccessDocument::VEHICLE_PASS_SP,
      status: AccessDocument::QUALIFIED,
      delivery_method: AccessDocument::DELIVERY_NONE,
      source_year: Current.year
    )
    @sap = AccessDocument.create!(
      person: @ranger,
      type: AccessDocument::SAP,
      status: AccessDocument::QUALIFIED,
      delivery_method: AccessDocument::DELIVERY_EMAIL,
      access_date: Date.new(Current.year, 8, 26),
      source_year: Current.year
    )

    Setting.find_or_create_by!(name: Setting::TAS_SPECIAL_PRICE_TICKET_COST).update!(value: "250")
    Setting.find_or_create_by!(name: Setting::TAS_SPECIAL_PRICE_VEHICLE_PASS_COST).update!(value: "75")
    Setting.find_or_create_by!(name: Setting::TAS_LSD_TICKET_COST).update!(value: "575")
    Setting.find_or_create_by!(name: Setting::TAS_LSD_VEHICLE_PASS_COST).update!(value: "150")
    Setting.find_or_create_by!(name: Setting::TICKET_MAIL_STANDARD_PRICE).update!(value: "20")
    Setting.find_or_create_by!(name: Setting::TICKET_MAIL_PRIORITY_PRICE).update!(value: "30")
    Setting.find_or_create_by!(name: Setting::TAS_SUBMIT_DATE).update!(value: "#{Current.year}-07-11 23:59:00")
    Setting.find_or_create_by!(name: Setting::TAS_PAY_BY_DATE_TIME).update!(value: "#{Current.year}-07-31 18:00:00")
    Setting.find_or_create_by!(name: Setting::TAS_LSD_PAY_BY_DATE_TIME).update!(value: "#{Current.year}-07-22 18:00:00")
    Setting.find_or_create_by!(name: Setting::TAS_BOX_OFFICE_OPEN_DATE).update!(value: "#{Current.year}-08-23 12:00:00")
    Setting.find_or_create_by!(name: Setting::TAS_DEFAULT_SOSAP_DATE).update!(value: "#{Current.year}-08-26")
    Rails.cache.clear
  end

  teardown do
    Current.reset
    travel_back
  end

  def drawer_scroll_top
    page.evaluate_script("document.querySelector('.drawer-content')?.scrollTop ?? window.scrollY")
  end

  def set_desktop
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
                                    width: 1280, height: 960, deviceScaleFactor: 1, mobile: false)
  end

  def active_element_id
    page.evaluate_script("document.activeElement?.id")
  end

  def add_lsd_items
    @lsd_ticket = AccessDocument.create!(
      person: @ranger,
      type: AccessDocument::LSD,
      status: AccessDocument::QUALIFIED,
      delivery_method: AccessDocument::DELIVERY_NONE,
      source_year: Current.year
    )
    @lsd_vp = AccessDocument.create!(
      person: @ranger,
      type: AccessDocument::VEHICLE_PASS_LSD,
      status: AccessDocument::QUALIFIED,
      delivery_method: AccessDocument::DELIVERY_NONE,
      source_year: Current.year
    )
  end

  test "claims ticket, pass, delivery, SAP, confirms Ranger order, and completes LSD order at desktop width" do
    add_lsd_items
    sign_in(@ranger)
    set_desktop
    visit me_tickets_path
    wait_for_controller "ticket-steps", ".rail-grid"

    # Scroll slightly so any jump back to 0 is caught.
    page.execute_script("document.querySelector('.drawer-content').scrollTop = 40")
    before_scroll = drawer_scroll_top

    # Claim the SPT: card stays selected and keeps focus without jumping scroll.
    find("#choice-ticket-#{@spt.id}").click
    assert_selector "#choice-ticket-#{@spt.id}[aria-pressed='true']"
    assert_selector "a[data-step='ticket']", text: /Special Price Ticket claimed/
    assert_equal before_scroll, drawer_scroll_top
    assert_eventually("pressed card should regain focus after morph") do
      active_element_id == "choice-ticket-#{@spt.id}"
    end

    # Next moves to Vehicle Pass and focuses #ticket-question.
    click_link "Next: Vehicle Pass"
    assert_selector ".rail-grid[data-ticket-steps-step-value='pass']"
    assert_eventually("Next should move focus to #ticket-question") do
      active_element_id == "ticket-question"
    end

    # Claim Vehicle Pass in place.
    find("#choice-pass-claim").click
    assert_selector "#choice-pass-claim[aria-pressed='true']"
    assert_selector "a[data-step='pass']", text: /Claimed/
    assert_eventually("pressed pass card should keep focus") do
      active_element_id == "choice-pass-claim"
    end

    # Next moves to Delivery; pick USPS Priority Mail.
    click_link "Next: Delivery"
    assert_selector ".rail-grid[data-ticket-steps-step-value='delivery']"
    assert_eventually("Next should focus Delivery question") do
      active_element_id == "ticket-question"
    end

    find("#choice-delivery-priority").click
    assert_selector "#choice-delivery-priority[aria-pressed='true']"
    assert_selector ".rail-total-amount", text: "$355"
    assert_eventually("pressed delivery card should keep focus") do
      active_element_id == "choice-delivery-priority"
    end

    # Claim SAP on early step, then go to Summary.
    click_link "Next: Setup Access Passes"
    assert_selector ".rail-grid[data-ticket-steps-step-value='early']"
    find("#choice-sap-claim").click
    assert_selector "#choice-sap-claim[aria-pressed='true']"

    click_link "Review and Confirm"
    assert_selector "h1", text: "Check Your Choices"
    assert_text "No Entry Before These Dates"
    assert_text "$355"

    check "I understand that nobody may enter before the date and time shown for them."
    click_button "Confirm My Choices"
    assert_selector "h1", text: "Your Ticketing Summary"
    assert_text "Your Choices Are Saved"
    assert_text "Pay $355 for your Ranger tickets"

    # Now complete the separate LSD order from the warning callout link.
    click_link "Go to LSD Items"
    assert_selector "h1", text: "Late Season Directed (LSD) Items"
    wait_for_controller "ticket-steps", ".rail-grid"

    find("#choice-lsd-both").click
    assert_selector "#choice-lsd-both[aria-pressed='true']"
    assert_selector ".rail-total-amount", text: "$725"

    click_link "Next: Delivery"
    assert_selector ".rail-grid[data-ticket-steps-step-value='delivery']"
    find("#choice-lsd-delivery-will-call").click
    assert_selector "#choice-lsd-delivery-will-call[aria-pressed='true']"

    within(".rail-stage-foot") { click_link "Confirm LSD Items" }
    assert_selector "h1", text: "Your Ticketing Summary"
    assert_text "Pay $725 for your LSD items"
    assert_text "This is a separate bill."
    assert_no_text "LSD Items Still Need You"
  end

  test "completes Ranger and LSD orders to the saved summary at 375px phone width without jumping" do
    add_lsd_items
    sign_in(@ranger)
    on_a_phone do
      visit me_tickets_path
      wait_for_controller "ticket-steps", ".rail-grid"

      page.execute_script("document.querySelector('.drawer-content').scrollTop = 60")
      before_scroll = drawer_scroll_top

      find("#choice-ticket-#{@spt.id}").click
      assert_selector "#choice-ticket-#{@spt.id}[aria-pressed='true']"
      assert_equal before_scroll, drawer_scroll_top

      click_link "Next: Vehicle Pass"
      assert_selector ".rail-grid[data-ticket-steps-step-value='pass']"
      find("#choice-pass-claim").click
      assert_selector "#choice-pass-claim[aria-pressed='true']"

      click_link "Next: Delivery"
      assert_selector ".rail-grid[data-ticket-steps-step-value='delivery']"
      find("#choice-delivery-will-call").click
      assert_selector "#choice-delivery-will-call[aria-pressed='true']"
      assert_selector ".rail-total-amount", text: "$325"

      within(".rail-total") { click_link "Review and Confirm" }
      assert_selector "h1", text: "Check Your Choices"
      click_button "Confirm My Choices"
      assert_selector "h1", text: "Your Ticketing Summary"
      assert_text "Your Choices Are Saved"

      click_link "Go to LSD Items"
      assert_selector "h1", text: "Late Season Directed (LSD) Items"
      find("#choice-lsd-ticket").click
      assert_selector "#choice-lsd-ticket[aria-pressed='true']"

      click_link "Next: Delivery"
      find("#choice-lsd-delivery-will-call").click
      assert_selector "#choice-lsd-delivery-will-call[aria-pressed='true']"

      within(".rail-stage-foot") { click_link "Confirm LSD Items" }
      assert_selector "h1", text: "Your Ticketing Summary"
      assert_text "Pay $575 for your LSD items"
    end
  end

  test "leaving with a typed, unsaved SO SAP name asks first" do
    @sap.update_column(:status, AccessDocument::CLAIMED)
    sign_in(@ranger)
    set_desktop
    visit me_tickets_path(step: "early")
    wait_for_controller "ticket-steps", ".rail-grid"
    wait_for_controller "unsaved-changes", "form[data-controller~='unsaved-changes']"

    fill_in "Person 1: Legal First and Last Name", with: "Sam Okafor"
    find("a[data-step='ticket']").click

    assert_selector "#turbo-confirm-modal dialog[open]", text: /Unsaved Changes/
    within("#turbo-confirm-modal dialog[open]") { click_button "Stay on Page" }
    assert_selector ".rail-grid[data-ticket-steps-step-value='early']"
    assert_equal "Sam Okafor", find_field("Person 1: Legal First and Last Name").value
  end

  test "pressing No Gift Ticket and No Vehicle Pass checks the card, keeps focus, and marks the rail Not claimed" do
    @spt.update_columns(status: AccessDocument::CLAIMED, delivery_method: AccessDocument::DELIVERY_WILL_CALL)
    gift = AccessDocument.create!(
      person: @ranger,
      type: AccessDocument::GIFT,
      status: AccessDocument::QUALIFIED,
      delivery_method: AccessDocument::DELIVERY_NONE,
      source_year: Current.year
    )

    sign_in(@ranger)
    set_desktop

    visit me_tickets_path(step: "gift")
    wait_for_controller "ticket-steps", ".rail-grid"
    gift_none = "choice-gift-#{gift.id}-none"
    assert_selector "##{gift_none}[aria-pressed='false']"

    find("##{gift_none}").click
    assert_selector "##{gift_none}[aria-pressed='true']"
    assert_selector "a[data-step='gift']", text: /Not claimed/
    assert_eventually("No Gift Ticket card should keep focus after morph") do
      active_element_id == gift_none
    end

    find("a[data-step='pass']").click
    assert_selector ".rail-grid[data-ticket-steps-step-value='pass']"
    assert_selector "#choice-pass-none[aria-pressed='false']"

    find("#choice-pass-none").click
    assert_selector "#choice-pass-none[aria-pressed='true']"
    assert_selector "a[data-step='pass']", text: /Not claimed/
    assert_eventually("No Vehicle Pass card should keep focus after morph") do
      active_element_id == "choice-pass-none"
    end
  end

  test "qualified SO SAP pre-fills the field and Claim SAPs adds them to entry dates and switches button to Save Names" do
    @sap.update_column(:status, AccessDocument::CLAIMED)
    AccessDocument.create!(
      person: @ranger,
      type: AccessDocument::SAPSO,
      status: AccessDocument::QUALIFIED,
      name: "Sam Okafor",
      access_date: Date.new(Current.year, 8, 27),
      delivery_method: AccessDocument::DELIVERY_EMAIL,
      source_year: Current.year
    )

    sign_in(@ranger)
    set_desktop

    visit me_tickets_path(step: "early")
    wait_for_controller "ticket-steps", ".rail-grid"

    assert_equal "Sam Okafor", find_field("Person 1: Legal First and Last Name (not claimed yet)").value
    assert_selector "a[data-step='early']", text: /1 other not claimed/
    assert_no_selector ".entry-panel", text: /Sam Okafor/

    click_button "Claim SAPs"
    assert_selector ".entry-panel", text: /Sam Okafor/
    assert_selector "input[type='submit'][value='Save Names']"
    assert_selector "a[data-step='early']", text: /Yours \+ 1 other/
  end
end
