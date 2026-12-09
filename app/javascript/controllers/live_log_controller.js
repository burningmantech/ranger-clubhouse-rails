import {Controller} from "@hotwired/stimulus"

/*
  The Live mode of Admin › Request Log and Admin › Action Logs (their
  _live.html.erb, fed by a LiveLogChannel).

  The feed's <turbo-cable-stream-source> is made here from its template, and
  only while the tab is showing. A hidden tab removes it, which unsubscribes
  and stops the channel's timer; showing the tab again makes a fresh one that
  names where the page stands -- its newest row, and the ids missing among its
  newest rows -- so the first tick back sends only what arrived meanwhile, and
  the channel goes on looking for rows still being saved. A page opened in a
  background tab subscribes when it is first shown. The page is kept out of
  Turbo's cache, so Back never restores a copy of the element that would
  subscribe a second time.

  Those names are fixed into the subscription when the element is made, and
  Action Cable sends the same subscription again when a dropped socket
  reopens. So a stream that was confirmed and then lost its connection is made
  again as well, and the reopened socket names where the page stands now
  rather than where it stood when the tab was last shown.

  Rows stay newest first: one that committed after newer ones were sent
  arrives on top of them and moves down to its place. Rows past the cap drop
  off the bottom as new ones land on top, and the table gives way to the empty
  state while it holds none. A feed without a confirmed subscription for
  longer than a reconnect takes -- refused, or the connection lost -- says so
  rather than looking live.
 */

// Longer than Action Cable waits before it reconnects (six seconds), so a blip
// passes without a word.
const STALL_GRACE_MS = 10_000

// Each entry's primary row id ends in its record's id (the _live_rows partials).
const recordId = (row) => Number(row.id.split("-").pop())

// Companion rows (such as an entry's collapsible detail row) follow their
// primary row and move, count, and drop with it as one logical entry.
const isCompanionRow = (row) => row.classList.contains("table-detail-row")

// An entry whose detail row is showing (toggle_controller lifts its hidden class).
const isOpen = (entry) => entry.rows.some((row) => isCompanionRow(row) && !row.classList.contains("hidden"))

export default class extends Controller {
    static targets = ["source", "rows", "table", "empty", "stalled"]
    static values = {cap: {type: Number, default: 200}, lookback: {type: Number, default: 100}}

    connect() {
        this.rowsObserver = new MutationObserver(() => this.rowsChanged())
        this.rowsObserver.observe(this.rowsTarget, {childList: true})
        // The stream element marks itself connected once the channel confirms
        // the subscription, and drops the mark when the socket closes.
        this.connectionObserver = new MutationObserver(() => this.watchConnection())
        this.connectionObserver.observe(this.element, {subtree: true, attributeFilter: ["connected"]})
        this.visibilityChanged = this.visibilityChanged.bind(this)
        document.addEventListener("visibilitychange", this.visibilityChanged)

        this.rowsChanged()
        this.visibilityChanged()
    }

    disconnect() {
        document.removeEventListener("visibilitychange", this.visibilityChanged)
        this.rowsObserver.disconnect()
        this.connectionObserver.disconnect()
        clearTimeout(this.stallTimer)
        this.dropStream()
    }

    rowsChanged() {
        this.placeLateRows()
        // Oldest first, past the cap -- but never an entry whose detail is open:
        // it stays until it is closed, and goes on the next change after that.
        const entries = this.entries()
        let extra = entries.length - this.capValue
        for (let i = entries.length - 1; i >= 0 && extra > 0; i--) {
            if (isOpen(entries[i])) continue
            for (const row of entries[i].rows) row.remove()
            extra--
        }

        const empty = this.rowsTarget.children.length === 0
        this.tableTarget.hidden = empty
        this.emptyTarget.hidden = !empty
    }

    // Group each primary entry row with any trailing companion rows so ordering,
    // cap trimming, and lookback count logical entries rather than raw <tr>s.
    entries() {
        const list = []
        for (const row of this.rowsTarget.children) {
            if (isCompanionRow(row)) {
                list[list.length - 1]?.rows.push(row)
            } else {
                list.push({id: recordId(row), rows: [row]})
            }
        }
        return list
    }

    // From the bottom up, an entry sitting above a newer one moves down past it
    // (along with any companion rows) into the entries below, which are in order
    // by then. Only entries that came late move, so the ones being read stay
    // where they are.
    placeLateRows() {
        for (const entry of this.entries().reverse()) {
            let next = entry.rows[entry.rows.length - 1].nextElementSibling
            if (!next || recordId(next) <= entry.id) continue

            while (next && recordId(next) > entry.id) {
                next = next.nextElementSibling
                while (next && isCompanionRow(next)) next = next.nextElementSibling
            }
            for (const row of entry.rows) this.rowsTarget.insertBefore(row, next)
        }
    }

    visibilityChanged() {
        if (document.hidden) {
            this.dropStream()
        } else if (!this.stream) {
            this.stream = document.importNode(this.sourceTarget.content.firstElementChild, true)
            this.nameWhereThePageStands(this.stream)
            this.element.append(this.stream)
        }
        this.watchConnection()
    }

    // The newest row the page holds (data-since), and the ids missing among
    // its newest rows (data-gaps): rows still being saved when the page got
    // them, which the channel goes on looking for. At most lookback of each.
    nameWhereThePageStands(stream) {
        const ids = this.entries().slice(0, this.lookbackValue).map((entry) => entry.id)
        if (!ids.length) return

        stream.dataset.since = ids[0]
        const gaps = []
        for (let i = 1; i < ids.length && gaps.length < this.lookbackValue; i++) {
            for (let id = ids[i - 1] - 1; id > ids[i] && gaps.length < this.lookbackValue; id--) gaps.push(id)
        }
        if (gaps.length) stream.dataset.gaps = gaps.join(",")
    }

    watchConnection() {
        if (this.stream?.hasAttribute("connected")) {
            this.confirmed = true
        } else if (this.confirmed) {
            // Confirmed once and now lost: made again, naming where the page stands now.
            this.dropStream()
            this.visibilityChanged()
            return
        }

        const waiting = this.stream && !this.stream.hasAttribute("connected")

        if (!waiting) {
            clearTimeout(this.stallTimer)
            this.stallTimer = null
            this.stalledTarget.hidden = true
        } else if (!this.stallTimer) {
            this.stallTimer = setTimeout(() => {
                this.stalledTarget.hidden = false
            }, STALL_GRACE_MS)
        }
    }

    dropStream() {
        this.stream?.remove()
        this.stream = null
        this.confirmed = false
    }
}
