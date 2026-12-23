# frozen_string_literal: true

require "application_system_test_case"
require "cgi"

# Exercises location_map_controller.js against the test harness's stand-in
# window.google.maps so real browser behaviour is verified without reaching
# Google.
class People::LocationMapTest < ApplicationSystemTestCase
  CANVAS = "[data-location-map-target='canvas']"
  ERROR = "[data-location-map-target='error']"
  MARKER = "[data-testid='map-marker']"
  SLIDE_OUT = "dialog#location-map-area[open]"

  def place(subject, city:, state:, lat:, lng:)
    subject.update!(country: "US", state:, city:)
    subject.update_columns(status: Person::ACTIVE, latitude: lat, longitude: lng,
                           geocoding_status: Person::GEOCODING_SUCCESS)
  end

  # Signs in an Admin with nobody on the map yet.
  def sign_in_reader
    Person.update_all(latitude: nil, longitude: nil)
    reader = person(:active_ranger)
    PersonRole.find_or_create_by!(person: reader, role: Role.find_or_create_by!(id: Role::ADMIN) { |role| role.title = "Admin" })
    sign_in(reader)
    reader
  end

  test "draws one bubble per area, sized by its count" do
    visit "/test_harness/location_map"

    assert_selector MARKER, count: 3
    markers = all(MARKER)
    assert_equal ["142", "24", "1"], markers.map(&:text)
    assert_equal [
      "Oakland, CA: 142 people",
      "Reno, NV: 24 people",
      '<b>Elko</b> & "East", NV: 1 person'
    ], markers.map { |marker| marker[:title] }

    # Three size tiers: >= 100 (h-14), 10..99 (h-11), < 10 (h-9).
    assert_selector "#{MARKER} div.h-14", text: "142"
    assert_selector "#{MARKER} div.h-11", text: "24"
    assert_selector "#{MARKER} div.h-9", text: "1"
  end

  test "clicking a bubble, or Enter on it, lists its people in a slide-out" do
    reader = sign_in_reader
    residents = [person(:ranger_with_custom_gender), person(:plate_collision_ranger)]
    residents.each { |resident| place(resident, city: "<b>Oakland</b>", state: "CA", lat: 37.8, lng: -122.3) }
    place(reader, city: "Reno", state: "NV", lat: 39.5, lng: -119.8)

    visit "/test_harness/location_map"
    assert_selector MARKER, count: 3
    oakland, reno = all(MARKER).first(2)

    oakland.click
    within SLIDE_OUT do
      # What people typed as their city is text, never markup.
      assert_selector "h3", text: "<b>Oakland</b>, CA"
      assert_text "2 people"
      residents.each { |resident| assert_selector "tbody tr", text: /#{Regexp.escape(resident.callsign)}\s+active/ }
      click_button "Close modal"
    end
    assert_no_selector "dialog"

    reno.send_keys(:enter)
    within(SLIDE_OUT) { assert_selector "tbody tr", text: reader.callsign, count: 1 }
    page.send_keys(:escape)
    assert_no_selector "dialog"

    # The same bubble again: the frame already names this address.
    reno.click
    assert_selector SLIDE_OUT, text: reader.callsign

    # A Turbo preview brings back a copy of the page as it was left, this
    # dialog in it. The copy stays shut; without the preview it would open.
    page.execute_script(<<~JS)
      const dialog = document.querySelector("#location-map-area")
      window.copy = dialog.cloneNode(true)
      window.copy.removeAttribute("open")
      dialog.remove()
      document.documentElement.setAttribute("data-turbo-preview", "")
      document.body.append(window.copy)
    JS
    wait_for_controller("modal", "#location-map-area")
    assert_no_selector SLIDE_OUT
    page.execute_script(<<~JS)
      window.copy.remove()
      document.documentElement.removeAttribute("data-turbo-preview")
      setTimeout(() => document.body.append(window.copy))
    JS
    assert_selector SLIDE_OUT
  end

  test "a bubble spins until its people arrive, and says so when they cannot" do
    reader = sign_in_reader
    place(reader, city: "Reno", state: "NV", lat: 39.5, lng: -119.8)
    visit "/test_harness/location_map"
    assert_selector MARKER, count: 3
    oakland, reno = all(MARKER).first(2)

    page.execute_script(<<~JS)
      window.realFetch = window.fetch
      window.fetch = () => new Promise((_, reject) => { window.dropConnection = () => reject(new TypeError("Failed to fetch")) })
    JS

    # Another bubble takes over the wait.
    oakland.click
    assert_selector "#{MARKER} .animate-spin", count: 1
    assert_no_text "142"
    reno.click
    assert_selector "#{MARKER} .animate-spin", count: 1
    assert_equal "142", oakland.text

    page.execute_script("window.dropConnection()")
    assert_selector "[role='alert']", text: "Unable to load the people in that area.", count: 1
    assert_no_selector "#{MARKER} .animate-spin"
    assert_equal "24", reno.text
    # An address left here is asked for again by Back.
    assert_no_selector "turbo-frame#modal[src]", visible: :all

    # A second failure takes the first one's place.
    reno.click
    page.execute_script("window.dropConnection()")
    assert_no_selector "#{MARKER} .animate-spin"
    assert_selector "[role='alert']", text: "Unable to load the people in that area.", count: 1

    page.execute_script("window.fetch = window.realFetch")
    reno.click
    assert_selector SLIDE_OUT, text: reader.callsign
    assert_equal "24", reno.text(:all)
  end

  test "bubbles are not buttons for a reader who may not see who lives there" do
    visit "/test_harness/location_map?people=0"

    assert_selector MARKER, count: 3
    assert_no_selector "#{MARKER}[role='button'], #{MARKER} .cursor-pointer"
  end

  test "the slide-out keeps the focus clear of its title bar and its edges clear of a notch" do
    sign_in_reader
    Person.find_each { |resident| place(resident, city: "Reno", state: "NV", lat: 39.5, lng: -119.8) }
    visit "/test_harness/location_map"

    on_a_phone(height: 300) do
      all(MARKER)[1].click
      assert_selector "#{SLIDE_OUT} tbody a", minimum: 10

      # The eighth callsign just under the bar, then back two.
      page.execute_script(<<~JS)
        const box = document.querySelector("#location-map-area .modal-box")
        const link = box.querySelectorAll("tbody a")[7]
        box.scrollTop += link.getBoundingClientRect().top - box.querySelector(".modal-header-bar").getBoundingClientRect().bottom - 4
        link.focus({ preventScroll: true })
      JS
      2.times { page.send_keys([:shift, :tab]) }
      focused, bar = page.evaluate_script(<<~JS)
        [document.activeElement.getBoundingClientRect().top,
         document.querySelector("#location-map-area .modal-header-bar").getBoundingClientRect().bottom]
      JS
      assert_operator focused, :>=, bar

      page.driver.browser.execute_cdp("Emulation.setSafeAreaInsetsOverride", insets: { right: 59, bottom: 21 })
      close = "document.querySelector('#location-map-area .modal-header-bar button').getBoundingClientRect().right"
      assert_eventually { page.evaluate_script("innerWidth - #{close}") >= 59 }
    ensure
      page.driver.browser.execute_cdp("Emulation.setSafeAreaInsetsOverride", insets: {})
    end
  end

  test "theme toggle rebuilds the map in the new colorScheme while keeping center and zoom" do
    visit "/test_harness/location_map"

    assert_selector "#{CANVAS}[data-color-scheme='LIGHT'][data-build-count='1']"
    assert_selector MARKER, count: 3

    page.execute_script(<<~JS)
      window.__testLastMap.setCenter({ lat: 38.5, lng: -120.5 })
      window.__testLastMap.setZoom(9)
      document.documentElement.classList.add("dark")
      document.documentElement.dataset.theme = "dark"
    JS

    assert_selector "#{CANVAS}[data-color-scheme='DARK'][data-build-count='2'][data-center='38.5,-120.5'][data-zoom='9']"
    assert_selector MARKER, count: 3

    page.execute_script(<<~JS)
      document.documentElement.classList.remove("dark")
      document.documentElement.dataset.theme = "light"
    JS

    assert_selector "#{CANVAS}[data-color-scheme='LIGHT'][data-build-count='3'][data-center='38.5,-120.5'][data-zoom='9']"
    assert_selector MARKER, count: 3
  end

  test "load failure shows the error notice and hides the canvas" do
    visit "/test_harness/location_map?fail=1"

    assert_selector ERROR, text: "The map could not be loaded. The table lists the same areas."
    assert_selector CANVAS, visible: :hidden
  end

  test "gm_authFailure hides the canvas and shows the error notice" do
    visit "/test_harness/location_map"
    assert_selector MARKER, count: 3

    page.execute_script("window.gm_authFailure()")

    assert_selector ERROR, text: "The map could not be loaded. The table lists the same areas."
    assert_selector CANVAS, visible: :hidden
  end

  test "encodes browser key characters in the script URL and handles script onerror" do
    visit "/test_harness/location_map?intercept_script=1&key=#{CGI.escape("key+1&bad=2")}"

    assert_selector ERROR, text: "The map could not be loaded. The table lists the same areas."
    assert_selector CANVAS, visible: :hidden

    src = page.evaluate_script("document.documentElement.dataset.scriptSrc")
    assert_includes src, "key=key%2B1%26bad%3D2"
    assert_not_includes src, "&bad=2"
  end

  test "does nothing on a Turbo preview" do
    visit "/test_harness/location_map?preview=1"

    assert_selector CANVAS
    assert_no_selector MARKER
    assert_equal "undefined", page.evaluate_script("typeof window.gm_authFailure")
  end

  test "disconnect cleans up observer, auth handler, and canvas; reconnecting draws afresh" do
    visit "/test_harness/location_map"
    assert_selector MARKER, count: 3
    assert_equal "function", page.evaluate_script("typeof window.gm_authFailure")

    page.execute_script(<<~JS)
      window.__detachedMap = document.querySelector("[data-controller='location-map']")
      window.__detachedMap.remove()
    JS

    assert_no_selector "[data-controller='location-map']"
    assert_equal "undefined", page.evaluate_script("typeof window.gm_authFailure")
    assert_equal 0, page.evaluate_script("window.__detachedMap.querySelector('[data-location-map-target=\"canvas\"]').children.length")

    # Theme change while disconnected does not rebuild the detached element.
    page.execute_script(<<~JS)
      document.documentElement.classList.add("dark")
      document.documentElement.dataset.theme = "dark"
    JS
    assert_equal "1", page.evaluate_script("window.__detachedMap.querySelector('[data-location-map-target=\"canvas\"]').dataset.buildCount")

    # Reconnecting draws afresh in the current dark theme and reinstalls gm_authFailure.
    page.execute_script("document.getElementById('fixture-root').appendChild(window.__detachedMap)")

    assert_selector "#{CANVAS}[data-color-scheme='DARK'][data-build-count='2']"
    assert_selector MARKER, count: 3
    assert_equal "function", page.evaluate_script("typeof window.gm_authFailure")
  end
end
