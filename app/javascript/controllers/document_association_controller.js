import { Controller } from "@hotwired/stimulus";

// The document form asks what the document belongs to in one of three fields: a
// team, a position, or a tag. The chosen type (data-types) decides which one
// shows. The three share a name, so the others are disabled, which leaves them
// out of what is sent.
export default class extends Controller {
    static targets = ["type", "field"];

    // The browser can restore another type than the server drew for (Back).
    connect() {
        this.sync();
    }

    sync() {
        this.fieldTargets.forEach(field => {
            const shown = field.dataset.types.split(" ").includes(this.typeTarget.value);

            field.hidden = !shown;
            field.querySelector("select, input").disabled = !shown;
        });
    }
}
