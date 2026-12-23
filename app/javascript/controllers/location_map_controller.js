import { Controller } from "@hotwired/stimulus"

const CALLBACK_NAME = "__clubhouseGoogleMapsReady"
// City level. Positions are area centres, so a closer view would only
// suggest an exactness they do not have.
const MAX_ZOOM = 11

// Every class is written whole, here and in BUBBLE_SIZE: Tailwind reads this
// file as text and compiles only the names it can see.
const BUBBLE = "inline-flex items-center justify-center rounded-full bg-primary text-primary-content border-2 border-base-100 shadow-sm font-semibold leading-none"
// By count: under 10, under 100, and the rest. The smallest is 36px, the touch floor.
const BUBBLE_SIZE = Object.freeze({
  small: "min-w-9 h-9 px-2 text-sm",
  medium: "min-w-11 h-11 px-2 text-sm",
  large: "min-w-14 h-14 px-2.5 text-base"
})

// Stands in for a bubble's number while its people are fetched.
const SPINNER = '<i class="fa-solid fa-spinner animate-spin" aria-hidden="true"></i>'

// Google's script is loaded once per page session and shared by every visit.
let mapsApiPromise = null
// Google reports a refused key once, and the script cannot be loaded again
// with another, so the refusal holds until the page is reloaded.
let keyRefused = false

function loadGoogleMaps(apiKey) {
  if (window.google?.maps?.importLibrary) return Promise.resolve(window.google.maps)

  mapsApiPromise ??= new Promise((resolve, reject) => {
    const script = document.createElement("script")

    window[CALLBACK_NAME] = () => {
      delete window[CALLBACK_NAME]
      resolve(window.google.maps)
    }

    script.src = `https://maps.googleapis.com/maps/api/js?key=${encodeURIComponent(apiKey)}&loading=async&v=weekly&callback=${CALLBACK_NAME}`
    script.async = true
    // Forget a failed load so the next visit tries again.
    script.onerror = () => {
      delete window[CALLBACK_NAME]
      mapsApiPromise = null
      script.remove()
      reject(new Error("Google Maps did not load"))
    }

    document.head.appendChild(script)
  })

  return mapsApiPromise
}

function bubbleSize(count) {
  if (count >= 100) return BUBBLE_SIZE.large
  if (count >= 10) return BUBBLE_SIZE.medium
  return BUBBLE_SIZE.small
}

function peopleCount(count) {
  return `${count.toLocaleString()} ${count === 1 ? "person" : "people"}`
}

// Connects to data-controller="location-map" on people/location_map/_map.
// Draws the report's areas on a Google map, one numbered bubble each; clicking
// one lists its people in a slide-out (people/location_map/area), for a reader
// the page gave an areaUrl. The API is loaded on the first visit that needs it.
// A load that fails, or a key Google refuses, swaps the map for a notice: the
// table below lists the same areas.
export default class extends Controller {
  static targets = ["canvas", "error", "areaError"]
  static values = { key: String, mapId: String, areas: Array, areaUrl: String }

  // Counts draws, so one that finishes after a newer one began, or after
  // disconnect, is dropped. Never reset: a reconnect must outnumber the old.
  initialize() {
    this.drawToken = 0
  }

  connect() {
    // The preview is a stale copy shown for a moment; the real page draws.
    if (document.documentElement.hasAttribute("data-turbo-preview")) return

    this.failed = false
    this.canvasTarget.classList.remove("hidden")
    this.errorTarget.classList.add("hidden")
    if (keyRefused) return this.showFailure()

    // Google calls this global when it refuses the key.
    this.keyRefused = () => {
      keyRefused = true
      this.showFailure()
    }
    window.gm_authFailure = this.keyRefused

    this.observeTheme()
    this.renderMap()
  }

  disconnect() {
    this.drawToken += 1
    this.themeObserver?.disconnect()
    if (window.gm_authFailure === this.keyRefused) delete window.gm_authFailure
    this.stopWaiting?.()
    this.clearMap()
  }

  async renderMap(view = null) {
    const token = ++this.drawToken

    try {
      this.libraries ||= await this.loadLibraries()
      if (token === this.drawToken) this.drawMap(this.libraries, view)
    } catch {
      if (token === this.drawToken) this.showFailure()
    }
  }

  async loadLibraries() {
    const maps = await loadGoogleMaps(this.keyValue)
    const [{ Map }, { AdvancedMarkerElement }, { LatLngBounds, ColorScheme }] =
      await Promise.all([
        maps.importLibrary("maps"),
        maps.importLibrary("marker"),
        maps.importLibrary("core")
      ])

    return { Map, AdvancedMarkerElement, LatLngBounds, ColorScheme }
  }

  drawMap({ Map, AdvancedMarkerElement, LatLngBounds, ColorScheme }, view) {
    this.clearMap()
    this.drawnDark = this.isDark()

    this.map = new Map(this.canvasTarget, {
      mapId: this.mapIdValue,
      colorScheme: this.drawnDark ? ColorScheme.DARK : ColorScheme.LIGHT,
      maxZoom: MAX_ZOOM,
      zoomControl: true,
      streetViewControl: false,
      mapTypeControl: false
    })

    const bounds = new LatLngBounds()
    this.markers = this.areasValue.map((area) => {
      const position = { lat: area.lat, lng: area.lng }
      bounds.extend(position)

      const bubble = this.buildBubble(area.count)
      const marker = new AdvancedMarkerElement({
        map: this.map,
        position,
        title: `${area.label}: ${peopleCount(area.count)}`,
        gmpClickable: this.hasAreaUrlValue,
        content: bubble
      })
      if (this.hasAreaUrlValue) {
        bubble.classList.add("cursor-pointer")
        marker.addEventListener("gmp-click", () => this.openArea(area, bubble))
      }
      return marker
    })

    if (view) {
      this.map.setCenter(view.center)
      this.map.setZoom(view.zoom)
    } else {
      this.map.fitBounds(bounds)
    }
  }

  buildBubble(count) {
    const bubble = document.createElement("div")
    bubble.className = [BUBBLE, bubbleSize(count)].join(" ")
    bubble.textContent = count.toLocaleString()
    return bubble
  }

  // Asked for one area at a time: a page of every area's people could name
  // thousands. The bubble spins until the answer arrives, or until another one
  // is clicked: Turbo then drops this request without a word.
  openArea({ count, lat, lng }, bubble) {
    const frame = document.getElementById("modal")
    const url = new URL(this.areaUrlValue, window.location.origin)
    url.searchParams.set("lat", lat)
    url.searchParams.set("lng", lng)

    this.stopWaiting?.()
    const waiting = new AbortController()
    this.stopWaiting = () => {
      waiting.abort()
      bubble.textContent = count.toLocaleString()
    }
    frame.addEventListener("turbo:before-fetch-response", this.stopWaiting, { signal: waiting.signal })
    frame.addEventListener("turbo:fetch-request-error", () => {
      this.stopWaiting()
      this.showAreaError(frame)
    }, { signal: waiting.signal })

    bubble.innerHTML = SPINNER
    Turbo.visit(url, { frame: "modal" })
  }

  // The frame lets go of the address, or Back would ask it again and open the
  // slide-out by itself. One notice at a time: it stays until it is closed.
  showAreaError(frame) {
    frame.removeAttribute("src")

    const toast = this.areaErrorTarget.content.firstElementChild.cloneNode(true)
    document.getElementById(toast.id)?.remove()
    document.getElementById("toast-container").append(toast)
  }

  // A map's colorScheme is fixed when it is made, so a change of theme makes
  // a new map where the old one was looking.
  observeTheme() {
    this.themeObserver = new MutationObserver(() => {
      if (this.failed || this.isDark() === this.drawnDark) return

      this.renderMap(this.currentView())
    })
    this.themeObserver.observe(document.documentElement, {
      attributes: true,
      attributeFilter: ["data-theme"]
    })
  }

  currentView() {
    const center = this.map?.getCenter()
    const zoom = this.map?.getZoom()
    return center && zoom != null ? { center, zoom } : null
  }

  isDark() {
    return document.documentElement.classList.contains("dark")
  }

  showFailure() {
    this.failed = true
    this.drawToken += 1
    this.clearMap()
    this.canvasTarget.classList.add("hidden")
    this.errorTarget.classList.remove("hidden")
  }

  // Empties the canvas as well: a page restored by Back arrives holding the
  // last map's markup, with nothing behind it.
  clearMap() {
    this.markers?.forEach((marker) => { marker.map = null })
    this.markers = this.map = null
    this.canvasTarget.replaceChildren()
  }
}
