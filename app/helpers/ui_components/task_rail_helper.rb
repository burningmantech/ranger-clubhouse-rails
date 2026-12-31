# frozen_string_literal: true

module UiComponents
  # Shared row link and state icons for a Task Rail (HQ Shift Check In/Out
  # and Me › Tickets & Stuff).
  module TaskRailHelper
    LINK_CLASSES = "review-line no-decoration flex items-center gap-3 px-3 py-2 min-h-16 hover:bg-base-200"

    # Render one row link in a Task Rail.
    #
    # @param task [#title, #status, #state] step/task object
    # @param url [String] destination URL
    # @param current [Boolean] whether this row is currently open
    # @param state [Symbol] icon state override (defaults to task.state)
    def ui_task_rail_link(task, url, current:, state: task.state, **options)
      options = options.dup
      options[:class] = class_names(LINK_CLASSES, options.delete(:class))
      options[:data] = { turbo_action: "replace" }.merge(options.delete(:data) || {})
      options[:aria] = (options.delete(:aria) || {}).merge(current: ("true" if current))

      title_class = %i[later none].include?(task.state) ? "text-stone-muted" : "text-heading"
      status_class = %i[open needed].include?(task.state) ? "text-body" : "text-stone-muted"

      link_to url, **options do
        safe_join([
          tag.span(task_state_icon(state), class: "text-lg"),
          tag.span(class: "min-w-0") do
            safe_join([
              tag.span(task.title, class: "block font-semibold #{title_class}"),
              tag.span(task.status, class: "block text-sm #{status_class}")
            ])
          end
        ])
      end
    end

    # State icon on a Task Rail row.
    def task_state_icon(state)
      case state
      when :done then fa_icon("circle-check", :solid, class: "icon-success", label: "Done")
      when :next then fa_icon("arrow-right", :solid, class: "text-primary", label: "Next")
      when :needed then fa_icon("circle-exclamation", :solid, class: "icon-warning", label: "Needs you")
      when :open then fa_icon("circle", :regular, class: "text-body", label: "To do")
      when :none then fa_icon("circle-minus", :solid, class: "text-stone-icon", label: "Nothing to do")
      else fa_icon("clock", :regular, class: "text-stone-icon", label: "Later")
      end
    end
  end
end
