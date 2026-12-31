import { Controller } from "@hotwired/stimulus";

// Keeps focus steady on the /me/tickets Task Rail across in-place Turbo morphs:
// - when the step changes after connect, focus #ticket-question so the browser
//   scrolls it into view
// - remember the pressed choice card's id at turbo:submit-start and restore
//   focus without scrolling after turbo:morph if nothing else has focus
export default class extends Controller {
    static values = { step: String };

    connect() {
        this.lastStep = this.stepValue;
        this.submittedId = null;
        this.handleSubmitStart = this.handleSubmitStart.bind(this);
        this.handleMorph = this.handleMorph.bind(this);
        this.element.addEventListener("turbo:submit-start", this.handleSubmitStart);
        document.addEventListener("turbo:morph", this.handleMorph);
    }

    disconnect() {
        this.element.removeEventListener("turbo:submit-start", this.handleSubmitStart);
        document.removeEventListener("turbo:morph", this.handleMorph);
    }

    handleSubmitStart(event) {
        const submitter = event.detail?.formSubmission?.submitter;
        this.submittedId = submitter?.id || null;
    }

    handleMorph() {
        if (this.stepValue !== this.lastStep) {
            this.lastStep = this.stepValue;
            this.submittedId = null;
            document.getElementById("ticket-question")?.focus();
            return;
        }

        if (!this.submittedId) return;

        const id = this.submittedId;
        this.submittedId = null;
        if (!document.activeElement || document.activeElement === document.body) {
            document.getElementById(id)?.focus({ preventScroll: true });
        }
    }
}
