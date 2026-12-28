# frozen_string_literal: true

module UiComponents
  # A button and the slide-out dialog it opens on demand.
  module UiSlideOutHelper
    # One About slide-out per page, so the id is fixed rather than invented at
    # each call site.
    ABOUT_ID = "page-about"

    def ui_slide_out(id, title, label, variant, icon: nil, wrapper_class: nil, **options, &block)
      tag.div(class: wrapper_class, data: { controller: "dialog" }) do
        safe_join([
                    button_action(label, variant, **options, icon:, icon_type: :solid,
                                                  aria: { haspopup: "dialog", controls: id },
                                                  data: { action: "dialog#open" }),
                    modal(id:, placement: "end", on_demand: true) { |m| m.title(title) + m.body(&block) }
                  ])
      end
    end

    # Page explanation ("About This Report", "How This Page Works"). Left off
    # paper because paper cannot open it.
    def ui_about(label, **options, &block)
      wrapper_class = class_names("print:hidden", options.delete(:class) { "my-4" })

      ui_slide_out(ABOUT_ID, label, label, :ghost, icon: "circle-info", wrapper_class:, **options, &block)
    end
  end
end
