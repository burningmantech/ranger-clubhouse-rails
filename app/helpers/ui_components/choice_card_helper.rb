# frozen_string_literal: true

module UiComponents
  # A radio-style choice drawn as a full-width card button that saves on press
  # via Turbo replace. Cards sit inside a role="group" labelled by the question.
  module ChoiceCardHelper
    def ui_choice_group(labelled_by: "ticket-question", &block)
      tag.div(capture(&block), role: "group", aria: { labelledby: labelled_by }, class: "choice-group")
    end

    def ui_choice_card(title, url, params: {}, price: nil, selected: false, id:, confirm: nil, &block)
      form_data = { turbo_action: "replace" }
      form_data[:turbo_confirm] = confirm if confirm.present?

      mark = if selected
               fa_icon("circle-check", :solid, class: "text-primary")
             else
               fa_icon("circle", :regular)
             end

      body = capture(&block) if block

      button_to url,
                method: :patch,
                params:,
                form: { data: form_data },
                id:,
                class: class_names("choice-card", "choice-card-on" => selected),
                aria: { pressed: selected.to_s } do
        safe_join([
          tag.span(mark, class: "choice-mark"),
          tag.span(class: "choice-content") do
            safe_join([
              tag.span(class: "choice-head") do
                safe_join([
                  tag.span(title, class: "heading-title"),
                  (tag.span(price, class: "choice-price") if price.present?)
                ].compact)
              end,
              (tag.span(body, class: "choice-body") if body.present?)
            ].compact)
          end
        ])
      end
    end
  end
end
