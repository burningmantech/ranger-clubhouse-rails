import {Controller} from "@hotwired/stimulus"

// One mentor slot's Find by Callsign on the Mentor Assignment roster
// (training/mentoring/assignments/_roster): the button shows a callsign
// autocomplete, and the person taken from it joins the slot's select, in the
// group the server draws for mentors who do not hold the position, and is
// selected. The select is all the form posts, so the roster's fields are the
// same with or without a lookup.
export default class extends Controller {
    static targets = ["select", "panel", "button"]
    static values = {group: String}

    toggle() {
        const open = this.panelTarget.hidden
        this.panelTarget.hidden = !open
        this.buttonTarget.setAttribute("aria-expanded", String(open))
        this.input.value = ""
        this.input.setCustomValidity("")
        if (open) this.input.focus()
    }

    // Escape with no list up (the autocomplete keeps the one that closes its
    // list) closes the lookup and goes back to its button.
    close(event) {
        if (event.target !== this.input) return

        event.preventDefault()
        this.toggle()
        this.buttonTarget.focus()
    }

    // Enter in the lookup takes a suggestion or nothing: never sends the roster.
    hold(event) {
        if (event.target === this.input) event.preventDefault()
    }

    // Text never taken from the list names no one, and the roster posts only
    // the select: while it is there the browser refuses the save and says why,
    // rather than saving the slot without the person typed.
    typed() {
        this.input.setCustomValidity(this.input.value.trim() ? "Pick a callsign from the list, or clear this box." : "")
    }

    // The autocomplete shows its own line for any other failure.
    failed(event) {
        if (event.detail.kind !== "expired") return

        event.preventDefault()
        this.input.setCustomValidity("Your sign-in has ended. Sign in again in another tab, then search again.")
        this.input.reportValidity()
    }

    pick(event) {
        const {value, textValue} = event.detail
        const select = this.selectTarget
        if (![...select.options].some(option => option.value === value)) {
            let group = [...select.querySelectorAll("optgroup")].find(found => found.label === this.groupValue)
            if (!group) {
                group = document.createElement("optgroup")
                group.label = this.groupValue
                select.append(group)
            }
            group.append(new Option(textValue, value))
        }
        select.value = value
        select.dispatchEvent(new Event("change", {bubbles: true}))
        // Closing empties the text, where the autocomplete left the id.
        this.toggle()
        select.focus()
    }

    get input() {
        return this.panelTarget.querySelector("input")
    }
}
