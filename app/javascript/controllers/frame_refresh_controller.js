import { Controller } from "@hotwired/stimulus"

// Refreshes a Turbo Frame inside a form when a field changes, sending the
// current values of the named fields as query parameters so the rest of the
// form keeps what was typed.
// Used on the slot form (scheduling/slots/_form), the slot pair form
// (scheduling/slot_pairs/new), and the leadership member form
// (people/leadership_ledger/_form).
export default class extends Controller {
  static values = { url: String }

  refresh({ params: { frame, fields = [], clear = false } }) {
    const url = new URL(this.urlValue, window.location.origin)

    for (const name of fields) {
      const field = this.element.querySelector(`[name$="[${name}]"]`)
      if (field) url.searchParams.set(name, field.value)
    }

    const target = document.getElementById(frame)
    if (!target) return

    if (clear) {
      for (const select of target.querySelectorAll("select")) {
        select.value = ""
      }
    }

    target.src = url
  }

  // refresh cleared the selects, so a value here was picked while the frame loaded.
  keepPick({ target, detail: { newFrame } }) {
    for (const select of target.querySelectorAll("select")) {
      if (!select.value) continue

      const replacement = newFrame.querySelector(`select[name="${select.name}"]`)
      if (replacement && Array.from(replacement.options).some((option) => option.value === select.value)) {
        replacement.value = select.value
      }
    }
  }
}
