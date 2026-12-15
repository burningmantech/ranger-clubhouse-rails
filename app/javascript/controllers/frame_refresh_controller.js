import { Controller } from "@hotwired/stimulus"

// Refreshes a Turbo Frame inside a form when a field changes, sending the
// current values of the named fields as query parameters so the rest of the
// form keeps what was typed.
// Used on the slot form (scheduling/slots/_form) and the leadership member
// form (people/leadership_ledger/_form).
export default class extends Controller {
  static values = { url: String }

  refresh({ params: { frame, fields = [] } }) {
    const url = new URL(this.urlValue, window.location.origin)

    for (const name of fields) {
      const field = this.element.querySelector(`[name$="[${name}]"]`)
      if (field) url.searchParams.set(name, field.value)
    }

    const target = document.getElementById(frame)
    if (target) target.src = url
  }
}
