import {Controller} from "@hotwired/stimulus"

// Select mode on the mailbox's list column (common/messages/_workspace), beside
// checkbox-select-all, which keeps the count, "Select all" and the buttons.
// While data-selecting is on the column, the markup and components/messages.css
// show the checkboxes and the selection bar, and a row's link is inert: a tap
// that misses a checkbox must not open a conversation, which on /me marks it
// read.
//
// The mode ends when the list is drawn anew -- an action's answer, a search, a
// toggle in the pane, a page refresh -- since the ticks go with the old rows. An
// action the network drops leaves the list, and so the ticks.
export default class extends Controller {
    static targets = ["start", "line", "list"]

    connect() {
        this.startTarget.disabled = !this.hasListTarget
        // A page refresh can move the old rows, ticked and inert, into a new column.
        if (!this.selecting) this.set(false)
    }

    // An empty folder has no list, so nothing to select.
    listTargetConnected() {
        this.startTarget.disabled = false
    }

    listTargetDisconnected() {
        if (!this.element.isConnected) return

        this.startTarget.disabled = !this.hasListTarget
        if (!this.selecting) return

        this.set(false)
        // The button pressed went with the old bar; a search keeps its field's focus.
        if (document.activeElement === document.body) this.startTarget.focus()
    }

    start() {
        this.set(true)
        this.boxes?.toggleTarget.focus()
    }

    stop() {
        this.set(false)
        this.startTarget.focus()
    }

    // turbo:before-morph-attribute. A live reply morphs its row from a render
    // that knows nothing of the selection (common/messages/_list_reply). A page
    // refresh that morphs the column takes the mode off it first: it ends there,
    // or the rows would keep the inert this holds on to.
    keep(event) {
        const {attributeName} = event.detail
        if (attributeName === "data-selecting") {
            this.set(false)
        } else if (["checked", "inert"].includes(attributeName)) {
            event.preventDefault()
        }
    }

    // keydown. A checkbox belongs to the bar's form, so the browser would answer
    // Enter in one by pressing the form's first button.
    ignoreEnter(event) {
        if (event.key === "Enter" && event.target.type === "checkbox") event.preventDefault()
    }

    set(on) {
        this.element.toggleAttribute("data-selecting", on)
        this.lineTargets.forEach((line) => (line.inert = on))
        this.boxes?.setAll(() => false)
    }

    get selecting() {
        return this.element.hasAttribute("data-selecting")
    }

    get boxes() {
        return this.application.getControllerForElementAndIdentifier(this.element, "checkbox-select-all")
    }
}
