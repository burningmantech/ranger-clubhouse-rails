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
  INFO_WINDOW = "[data-testid='map-info-window']"

  test "draws one bubble per area and opens InfoWindow with literal text on click and Enter" do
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

    # Clicking opens the shared InfoWindow with label and count.
    markers.first.click
    assert_selector INFO_WINDOW, text: "Oakland, CA"
    assert_selector INFO_WINDOW, text: "142 people"

    # Clicking the marker with markup characters renders them literally and uses singular "1 person".
    markers.last.click
    assert_selector INFO_WINDOW, text: '<b>Elko</b> & "East", NV'
    assert_selector INFO_WINDOW, text: "1 person"
    assert_no_selector "#{INFO_WINDOW} b"

    # Pressing Enter on a focused marker opens its InfoWindow too.
    markers[1].send_keys(:enter)
    assert_selector INFO_WINDOW, text: "Reno, NV"
    assert_selector INFO_WINDOW, text: "24 people"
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
