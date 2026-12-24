# frozen_string_literal: true

require "application_system_test_case"

# The first-sign-in tour on /me: intro.js driven by the onboarding controller
# from the step templates in me/dashboard/_onboarding.
class Me::OnboardingTourTest < ApplicationSystemTestCase
  include MegaMenuTestHelper

  setup do
    @person = person(:active_ranger)
    offer_mega_menu_to(@person)
    Document.create!(association_type: Document::TYPE_CONTENT, association_key: Document::DASHBOARD_LINKS_RANGER_TAG,
                     description: "Dashboard links",
                     body: %(<p><a href="https://example.com/manual">Ranger Manual</a></p>),
                     person_create_id: @person.id, person_update_id: @person.id)
    sign_in(@person) # marks the person toured (SystemTestHelpers)
    @person.update_column(:on_boarded_at, nil)
  end

  test "a ranger is walked through the dashboard once, and the walk is recorded" do
    # Short enough that the dashboard scrolls, so Done has somewhere to come back from.
    page.driver.browser.manage.window.resize_to(1400, 600)
    visit me_root_path

    assert_selector ".introjs-tooltip-title", text: "Welcome, Ranger #{@person.callsign}"
    # A double-click moves one step here too, where nothing scrolls: intro.js
    # has counted the step before it redraws the popover.
    ready
    find(".introjs-nextbutton").double_click
    assert_selector ".introjs-tooltip-title", text: "Links Look Like This"
    assert_selector ".introjs-helperNumberLayer", text: "2 of 7"
    press "Next"
    # Above lg the open sidebar is the step; the hamburger is display:none and dropped.
    assert_selector "#sidebar-drawer-content.introjs-showElement"
    assert_selector ".introjs-tooltip-title", text: "Your Sidebar"
    press "Next"
    assert_selector ".introjs-tooltip-title", text: "The Menu Button"
    # The page's shortcuts stay out of the tour: the menu would be unclickable
    # under the overlay, and closing it with Escape would end the tour.
    page.driver.browser.action.key_down(:control).key_down(:shift).send_keys("k").key_up(:shift).key_up(:control).perform
    assert_no_selector "dialog[open]"
    press "Next"
    assert_selector ".account-menu.introjs-showElement"
    assert_selector ".introjs-tooltip-title", text: "Account Menu"
    press "Next"
    assert_selector ".account-menu.introjs-showElement"
    assert_selector ".introjs-tooltip-title", text: "File a Bug Report"
    # A double-click on Next moves one step: the second click lands while the
    # scroll to Links & Things is pending and is ignored.
    ready
    find(".introjs-nextbutton").double_click
    assert_selector "#links-and-things > [role=heading].introjs-showElement"
    assert_selector ".introjs-tooltip-title", text: "Links & Things"
    assert_eventually("the tour should have scrolled down to Links & Things") { scroll_top.positive? }
    assert_no_selector "#toast-container [role=status]"
    # Nothing intro.js focused or placed has moved the document itself.
    assert_equal 0, page.evaluate_script("document.scrollingElement.scrollTop")
    press "Done"

    assert_no_selector ".introjs-tooltip"
    assert_no_selector "[data-controller=onboarding]"
    assert_selector "#toast-container [role=status]", text: "Tour complete. Replay it any time from the Account menu."
    assert_toured
    assert_eventually("Done did not scroll the page back to the top") { scroll_top.zero? }
  ensure
    page.driver.browser.manage.window.resize_to(1400, 1400)
  end

  test "on a phone the sidebar step points at the hamburger" do
    on_a_phone do
      visit me_root_path

      assert_selector ".introjs-tooltip-title", text: "Welcome, Ranger"
      press "Next"
      assert_selector ".introjs-tooltip-title", text: "Links Look Like This"
      press "Next"
      assert_selector "#sidebar-toggle.introjs-showElement"
      assert_selector ".introjs-tooltip-title", text: "Your Sidebar"
      # The hidden drawer's step was dropped, so the Menu button comes next.
      press "Next"
      assert_selector "#menu-open-phone.introjs-showElement"
      assert_selector ".introjs-tooltip-title", text: "The Menu Button"
      # Hung from the button's right edge, its arrow under the button. A popover
      # too wide to fit there is centred by intro.js, its arrow under Search,
      # which is why components/introjs.css widens it from lg up only.
      assert_selector ".introjs-tooltip.introjs-bottom-right-aligned"
    end
  end

  test "skipping the tour counts as taking it, and a replay records nothing" do
    visit me_root_path
    assert_selector ".introjs-tooltip-title", text: "Welcome, Ranger"

    ready
    find(".introjs-skipbutton").click

    assert_no_selector ".introjs-tooltip"
    assert_no_selector "#toast-container [role=status]"
    assert_toured
    taken = @person.on_boarded_at

    visit me_root_path(tour: 1)
    assert_selector ".introjs-tooltip-title", text: "Welcome, Ranger"
    ready
    find(".introjs-skipbutton").click
    assert_no_selector ".introjs-tooltip"
    assert_no_selector "[data-controller=onboarding]"
    # A page load after the close: any write a replay sent would have landed
    # by the time the next request is served.
    visit me_root_path
    assert_no_selector ".introjs-tooltip"
    assert_equal taken, @person.reload.on_boarded_at
  end

  # A Ranger with no roles has no Menu button, and the tour has no step for
  # it: the sidebar step goes straight on to the Account Menu.
  test "a person the menu is not offered to gets no Menu step" do
    ranger = person(:ranger_with_custom_gender)
    sign_in(ranger)
    ranger.update_column(:on_boarded_at, nil)
    visit me_root_path

    assert_selector ".introjs-tooltip-title", text: "Welcome, Ranger"
    press "Next"
    assert_selector ".introjs-tooltip-title", text: "Links Look Like This"
    press "Next"
    assert_selector ".introjs-tooltip-title", text: "Your Sidebar"
    press "Next"
    assert_selector ".introjs-tooltip-title", text: "Account Menu"
    assert_selector ".introjs-helperNumberLayer", text: "4 of 6"
  end

  # intro.js writes the popover title as HTML, scripts included; a callsign is
  # text to it.
  test "a callsign with markup is shown as text in the welcome title" do
    @person.update_columns(callsign: "Test <b>Ranger</b>", callsign_normalized: "test<b>ranger</b>")
    visit me_root_path

    assert_selector ".introjs-tooltip-title", text: "Welcome, Ranger Test <b>Ranger</b>"
    assert_no_selector ".introjs-tooltip-title b"
  end

  # intro.js's controls are links with a button role and it traps no focus;
  # the controller keeps Tab among them and gives them the Space key.
  test "Tab stays in the popover and Space presses the focused control" do
    visit me_root_path
    assert_selector ".introjs-tooltip-title", text: "Welcome, Ranger"
    assert_selector ".introjs-skipbutton[aria-label='Skip the tour']"

    assert_eventually("Next did not take the focus") { focused_class.include?("introjs-nextbutton") }
    send_key :tab
    assert_eventually("Tab left the popover") { focused_class.include?("introjs-skipbutton") }
    send_key :tab
    assert_eventually("Tab did not come back to Next") { focused_class.include?("introjs-nextbutton") }
    send_key :space
    assert_selector ".introjs-tooltip-title", text: "Links Look Like This"
  end

  # intro.js takes its layers away a quarter second after it exits; a snapshot
  # that kept them would put a dead overlay over the page on Back.
  test "a visit away mid-tour leaves nothing of the tour in the cached page" do
    visit me_root_path
    assert_selector ".introjs-tooltip-title", text: "Welcome, Ranger"
    press "Next"
    press_when_shown "Links Look Like This"
    assert_selector "#sidebar-drawer-content.introjs-showElement"

    page.execute_script("Turbo.visit(#{me_profile_path.to_json})")
    assert_current_path me_profile_path
    assert_no_selector ".introjs-tour", visible: :all
    page.go_back
    assert_current_path me_root_path
    assert_no_selector ".introjs-tour", visible: :all
    assert_no_selector ".introjs-showElement", visible: :all
    assert_toured
  end

  private

  # intro.js's buttons are <a role="button"> with no href, which Capybara's
  # link and button selectors pass over unless told to read the role.
  def press(label)
    ready
    click_on label, enable_aria_role: true
  end

  def press_when_shown(title)
    assert_selector ".introjs-tooltip-title", text: title
    press "Next"
  end

  def send_key(key)
    ready
    page.driver.browser.action.send_keys(key).perform
  end

  # The controller swallows clicks and keys while a step is changing; <html>
  # says when it has stopped.
  def ready
    assert_selector "html[data-tour='ready']", visible: :all
  end

  def focused_class
    page.evaluate_script("document.activeElement.className").to_s
  end

  # The write is a fetch the controller sends as the tour closes, after the DOM
  # has nothing left to wait on.
  def assert_toured
    assert_eventually("on_boarded_at was not recorded") { @person.reload.on_boarded_at }
  end

  # /me scrolls inside the drawer's content pane, not the window.
  def scroll_top
    page.evaluate_script("document.querySelector('.drawer-content').scrollTop")
  end
end
