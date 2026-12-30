import UnsavedChanges from "controllers/unsaved_changes_controller";
import { announce } from "controllers/live_region";

const REPEAT_PRESS_HOLD_MS = 500;

// HQ Window shift page controller (Task Rail, layout A).
//
// Owns:
//  - giving this page's own forms the replace action so Turbo morphs in place
//  - holding stage buttons and links briefly across presses and morphs so accidental
//    double taps do not act on the next item (letting scanner Enter through)
//  - announcing check-marked completion messages through the layout's live region
//  - leave-page guards ("No Shift Started" and "Barcode Not Checked Out"),
//    exempting visits that stay on this page
//  - bringing the stage's slot into view once on load, focusing the barcode field or
//    stage heading after a morph without scrolling, and emptying the field when
//    the expired-asset dialog closes
//  - Next Person opening the navbar search bar
export default class extends UnsavedChanges {
    static targets = ["slot", "stageHeading", "done"];
    static outlets = ["search-bar"];

    static values = {
        warnNoShiftStarted: { type: Boolean, default: false }
    };

    initialize() {
        this.submitting = false;
        this.leaving = false;
        this.heldUntil = 0;
        this.announcedLine = null;
    }

    connect() {
        this.handleSubmitStart = this.handleSubmitStart.bind(this);
        this.handleSubmitEnd = this.handleSubmitEnd.bind(this);
        this.handleBeforeRender = this.handleBeforeRender.bind(this);
        this.handleLoad = this.handleLoad.bind(this);
        this.handleDialogClose = this.handleDialogClose.bind(this);
        document.addEventListener("turbo:submit-start", this.handleSubmitStart);
        document.addEventListener("turbo:submit-end", this.handleSubmitEnd);
        document.addEventListener("turbo:before-render", this.handleBeforeRender);
        document.addEventListener("turbo:load", this.handleLoad);
        // dialog `close` does not bubble, so listen in the capture phase.
        document.addEventListener("close", this.handleDialogClose, true);
        super.connect();
        if (this.hasSlotTarget) {
            this.slotTarget.scrollIntoView({ block: "nearest" });
        }
        this.focusBarcode();
    }

    disconnect() {
        super.disconnect();
        document.removeEventListener("turbo:submit-start", this.handleSubmitStart);
        document.removeEventListener("turbo:submit-end", this.handleSubmitEnd);
        document.removeEventListener("turbo:before-render", this.handleBeforeRender);
        document.removeEventListener("turbo:load", this.handleLoad);
        document.removeEventListener("close", this.handleDialogClose, true);
    }

    nextPerson() {
        if (this.hasSearchBarOutlet) {
            this.searchBarOutlet.open();
        }
    }

    get held() {
        return this.submitting || performance.now() < this.heldUntil;
    }

    hold() {
        this.heldUntil = Math.max(this.heldUntil, performance.now() + REPEAT_PRESS_HOLD_MS);
    }

    // The next item's button or link can land under the pointer when the stage
    // morphs, so a quick second tap (which iPad Safari sends as detail: 1) or
    // repeated Enter would act on it. Hold them briefly while submitting and
    // after each press or morph; let Enter-in-a-field through so barcode scans
    // are never dropped.
    ignoreRepeatPress(event) {
        const button = event.target.closest(".btn, a[href], button");
        if (!button) {
            return;
        }
        if (event.detail === 0 && button !== document.activeElement) {
            return;
        }
        if (this.held) {
            event.preventDefault();
            return;
        }
        this.hold();
    }

    // --- Leave-page guards -------------------------------------------------

    handleSubmitStart(event) {
        this.submitting = true;
        const form = event.detail?.formSubmission?.formElement;
        const action = form?.getAttribute("action");
        if (action && new URL(action, window.location.href).pathname.startsWith(window.location.pathname)) {
            // Give this page's own forms the replace action so Turbo morphs in
            // place even when the URL carries a query string; leave other forms
            // (search bar, sign out) on normal navigation.
            form.dataset.turboAction = "replace";
        }
    }

    handleSubmitEnd({ detail }) {
        this.submitting = false;
        this.hold();
        this.leaving = detail.success === true && detail.fetchResponse?.redirected === true;
    }

    handleBeforeRender() {
        this.leaving = false;
        this.hold();
    }

    // Links that stay on this page (task list, Skip, Cancel, form=) are
    // same-path visits and never raise the leave-page dialog.
    handleTurboBeforeVisit(event) {
        const url = new URL(event.detail.url, window.location.href);
        if (url.pathname === window.location.pathname) {
            return;
        }
        return super.handleTurboBeforeVisit(event);
    }

    guard() {
        if (this.submitting || this.leaving) {
            return null;
        }
        const hasBarcode = this.barcodeValue() !== "";
        if (this.warnNoShiftStartedValue) {
            const message = hasBarcode
                ? [
                    "Leave this page without starting a shift? The person stays off duty.",
                    "The barcode that was entered is not checked out either."
                ]
                : "Leave this page without starting a shift? The person stays off duty.";
            return {
                key: "shift",
                question: {
                    title: "No Shift Started",
                    message,
                    confirmLabel: "Leave Page",
                    cancelLabel: "Stay on Page"
                }
            };
        }
        if (hasBarcode) {
            return {
                key: "barcode",
                question: {
                    title: "Barcode Not Checked Out",
                    message: [
                        "Leave this page without checking out the asset?",
                        "A barcode was entered but not checked out. Stay on the page to check out " +
                            "the asset or clear the barcode field."
                    ],
                    confirmLabel: "Leave Page",
                    cancelLabel: "Stay on Page"
                }
            };
        }
        return null;
    }

    guardDeclined({ key }) {
        if (key === "barcode") {
            this.focusBarcode();
        }
    }

    barcodeValue() {
        return document.getElementById("checkout-barcode")?.value?.trim() ?? "";
    }

    // --- Focus & announcements ---------------------------------------------

    // After an action or task link lands, announce any completion message,
    // then focus the barcode field when present, else the stage heading,
    // without scrolling. Skip focus while a modal dialog owns it.
    handleLoad() {
        this.hold();
        if (this.hasDoneTarget) {
            this.announcedLine = announce(this.doneTarget.textContent.trim(), this.announcedLine);
        }
        if (document.querySelector("dialog[open]")) {
            return;
        }
        if (!this.focusBarcode() && this.hasStageHeadingTarget) {
            this.stageHeadingTarget.focus({ preventScroll: true });
        }
    }

    handleDialogClose(event) {
        const input = document.getElementById("checkout-barcode");
        if (input && event.target.id === "asset-expired-modal") {
            input.value = "";
        }
        if (!document.querySelector("dialog[open]")) {
            this.focusBarcode();
        }
    }

    focusBarcode() {
        const input = document.getElementById("checkout-barcode");
        if (!input) {
            return false;
        }
        input.focus({ preventScroll: true });
        return true;
    }
}
