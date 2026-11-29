import { Controller } from "@hotwired/stimulus"
import introJs from "intro.js"
import { patch } from "@rails/request.js"
import { scrollParent, scrollBehavior } from "controllers/scrolling"

// The first-sign-in tour (me/dashboard/_onboarding). Each step is a <template>
// target: data-element names what it points at (none: a centered popover),
// data-title and data-side the popover, and its content is the description.
// A selector resolves to its first visible match -- the hamburger below lg,
// the open sidebar above it; a selector list for the two Menu buttons -- and
// a step whose selector has no visible element is dropped, so one list serves
// every layout and a dashboard without a Links & Things section.
//
// Before each step intro.js asks toward (its onBeforeChange) and waits for the
// answer, so that is where the coming step's element is scrolled to the middle
// of the pane, smoothly. intro.js's own scroll is off: it jumps, parks the
// element under the navbar, and places its layers once, never again on a
// scroll of the pane everything on /me scrolls in.
//
// One move at a time. intro.js counts the step before it redraws the popover,
// draws the new one invisible but clickable for 300ms, and cannot refuse a
// Back; so from the start of a move until its popover shows, hold swallows
// every click and key but Escape. hold is also the keyboard intro.js lacks:
// its controls are <a role="button"> with no Tab trap, so Tab stays among
// them and Space presses the focused one.
//
// While the tour is up <html> carries data-tour: "moving" during a move,
// "ready" between them. dialog_controller reads it to keep the page's
// shortcuts out of the tour, and the system test waits on "ready".
//
// Every way the tour ends in the page (Done, the close button, Escape, a Turbo
// visit away) reports it once to the url value, so a dismissed tour does not
// come back at each sign-in; a full-page reload mid-tour records nothing. A
// replay (/me?tour=1) carries no url and writes nothing. intro.js leaves
// asynchronously, its layers a quarter second after exit, so finish takes
// them out itself: it is also the turbo:before-cache action, and a tour still
// in the page then would be cached, overlay and all, and shown dead on Back.
const CONTROLS = ".introjs-tooltip [role=button]:not(.introjs-hidden)"
// TourRoot's tooltipTransitionDuration: how long a new popover stays invisible.
const REVEAL = 300

export default class extends Controller {
  static targets = ["step", "toast"]
  static values = { url: String }

  connect() {
    this.behavior = scrollBehavior()
    this.pane = this.scroller()
    // intro.js places its layers once. If the pane was still gliding when a
    // step showed (the wait below gave up first), they are placed again here.
    this.pane.addEventListener("scrollend", this.place)
    // Before start(): intro.js adds its own capture listener to window there,
    // and listeners on one target run in the order they were added.
    for (const type of ["keydown", "click"]) addEventListener(type, this.hold, true)
    this.tour = introJs.tour().setOptions({
      steps: this.stepTargets.flatMap((template) => this.step(template)),
      // Next, Back, Done and "of": the labels follow the browser's language otherwise.
      language: "en_US",
      showBullets: false,
      showStepNumbers: true,
      hidePrev: true,
      disableInteraction: true,
      // A click on the dimmed page closes nothing. The × and Escape still close.
      exitOnOverlayClick: false,
      scrollToElement: false,
      overlayOpacity: 0.7,
      // no-decoration: base.css underlines every <a> without it.
      buttonClass: "btn btn-sm no-decoration"
    })
      .onBeforeChange((element) => this.toward(element))
      .onAfterChange(() => this.dress())
      // "done" is a click on Done, "end" Enter or the arrow key on the last
      // step, "skip" the × there.
      .onComplete((_step, reason) => { this.done = reason !== "skip" })
      .onExit(() => this.finish(true))
    // A tour that did not start is taken out of the page unrecorded, so hold
    // does not go on swallowing the page's input.
    this.tour.start().then((tour) => { if (!tour.hasStarted()) this.stop() },
                           (error) => { this.stop(); throw error })
  }

  disconnect() {
    this.finish()
  }

  step(template) {
    const { element: selector, title, side } = template.dataset
    const element = selector && this.visible(selector)
    if (selector && !element) return []
    // intro.js writes the title as HTML, scripts included, and the callsign in
    // it is text.
    return [{ element, title: this.escape(title), intro: template.innerHTML, position: side }]
  }

  escape(text) {
    const p = document.createElement("p")
    p.textContent = text
    return p.innerHTML
  }

  // Scroll the step's element to the middle of the pane, then let intro.js
  // move. In view already (a centered popover's element is the middle of the
  // window) means moving at once.
  toward(element) {
    this.move(true)
    if (this.inView(element)) return true

    element.scrollIntoView({ behavior: this.behavior, block: "center" })
    return new Promise((resolve) => this.afterScroll(() => resolve(true)))
  }

  inView(element) {
    const { top, bottom } = element.getBoundingClientRect()
    return top >= 0 && bottom <= innerHeight
  }

  // scrollend, where the browser has it, else a beat longer than the scroll.
  // this.pending cancels the wait.
  afterScroll(callback) {
    const pane = this.pane
    const settle = () => {
      this.cancelWait()
      callback()
    }
    const timer = setTimeout(settle, this.behavior === "smooth" ? 700 : 0)
    pane.addEventListener("scrollend", settle)
    this.pending = () => {
      clearTimeout(timer)
      pane.removeEventListener("scrollend", settle)
      this.pending = null
    }
  }

  cancelWait() {
    this.pending?.()
  }

  // intro.js builds a fresh popover for every step and focuses Next. The
  // footer buttons get their daisyUI variant by class (components/introjs.css
  // says why), and the × its name. intro.js copies the title into aria-label
  // on the dialog and on its heading as the escaped string, entities and all:
  // the heading's goes, and the dialog takes the heading's rendered text.
  dress() {
    setTimeout(() => this.move(false), REVEAL)
    const popover = document.querySelector(".introjs-tooltip")
    if (!popover) return

    popover.querySelector(".introjs-prevbutton")?.classList.add("btn-ghost")
    popover.querySelector(".introjs-nextbutton")?.classList.add("btn-primary")
    popover.querySelector(".introjs-skipbutton")?.setAttribute("aria-label", "Skip the tour")
    const title = popover.querySelector(".introjs-tooltip-title")
    if (title) {
      title.removeAttribute("aria-label")
      popover.setAttribute("aria-label", title.textContent)
    }
  }

  move(moving) {
    this.moving = moving
    if (this.tour) document.documentElement.dataset.tour = moving ? "moving" : "ready"
  }

  place = () => this.tour?.refresh()

  // Tab stays among the popover's controls at all times, a move included.
  hold = (event) => {
    const controls = [...document.querySelectorAll(CONTROLS)]
    if (event.key === "Tab" && controls.length) {
      event.preventDefault()
      const next = controls.indexOf(document.activeElement) + (event.shiftKey ? -1 : 1)
      controls.at(next % controls.length).focus({ preventScroll: true })
    }
    if (this.moving) {
      if (event.key !== "Escape") event.stopImmediatePropagation()
      return
    }
    if (event.key === " " && controls.includes(event.target)) {
      event.preventDefault()
      event.target.click()
    }
  }

  // The first visible match. daisyUI parks the phone drawer with visibility
  // and opacity, not display, so both have to count: checkVisibility with the
  // option names of Chrome 121+ and the earlier ones, where the browser has
  // it (Safari from 17.4), else offsetParent and the visibility property.
  visible(selector) {
    return [...document.querySelectorAll(selector)].find((el) => (el.checkVisibility
      ? el.checkVisibility({ visibilityProperty: true, opacityProperty: true, checkVisibilityCSS: true, checkOpacity: true })
      : el.offsetParent !== null && getComputedStyle(el).visibility !== "hidden"))
  }

  // exiting is true from intro.js's own onExit; from disconnect and the
  // before-cache action intro.js is told to leave here, which unhooks its
  // window listeners. Done leaves the page scrolled down to Links & Things, so
  // it goes back to the top, and says so with the toast the partial rendered
  // (the layout's toast-container, where every toast goes; the toast
  // controller connects to it there).
  finish(exiting) {
    if (!this.tour) return

    this.stop(exiting)
    if (this.done) {
      this.pane.scrollTo({ top: 0, behavior: this.behavior })
      document.getElementById("toast-container")?.append(this.toastTarget.content.cloneNode(true))
    }
    // The popover button that had the focus is gone.
    this.visible("#menu-open, #menu-open-phone")?.focus({ preventScroll: true })
    this.element.remove()
    if (this.urlValue) patch(this.urlValue)
  }

  // Takes the tour out of the page, at once and without recording it.
  stop(exiting) {
    const tour = this.tour
    if (!tour) return

    this.tour = null
    this.cancelWait()
    for (const type of ["keydown", "click"]) removeEventListener(type, this.hold, true)
    this.pane.removeEventListener("scrollend", this.place)
    delete document.documentElement.dataset.tour
    if (exiting !== true) tour.exit(true).catch(() => {})
    document.querySelectorAll(".introjs-tour, .introjsFloatingElement").forEach((el) => el.remove())
    document.querySelectorAll(".introjs-showElement")
      .forEach((el) => el.classList.remove("introjs-showElement", "introjs-relativePosition"))
  }

  // The nearest ancestor that scrolls. On /me that is the drawer's content
  // pane, not the window: the document there is viewport-high.
  scroller() {
    return scrollParent(this.element) || document.scrollingElement
  }
}
