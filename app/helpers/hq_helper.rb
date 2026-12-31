# frozen_string_literal: true

# View helpers for the HQ Window Interface shell and pages.
# Ported from the Ember hq templates (port/templates/hq.hbs,
# port/components/hq-provision-info.hbs, port/constants/event-periods.js).
module HqHelper
  # Rows of the provision-info Meals table (port/constants/event-periods.js).
  EVENT_PERIOD_ROWS = [
    { key: :pre, label: "Pre-Event" },
    { key: :event, label: "Event Week" },
    { key: :post, label: "Post-Event" }
  ].freeze

  # Turbo frame id the Tickets & Provisions modal lazy-loads its tables into.
  TICKETS_PROVISIONS_FRAME = "hq-tickets-provisions-progress"

  # "an Alpha" / "a Prospective" (Ember {{if person.isAlpha ...}}).
  def hq_pnv_noun(person)
    person.status == Person::ALPHA ? "an Alpha" : "a Prospective"
  end

  # Progress-item threshold for display: credit thresholds are floats
  # ("19.00"), hour thresholds are whole hours ("60").
  def hq_threshold_display(item)
    if item.measure == TicketsAndProvisionsProgress::MEASURE_CREDITS
      credit_format_short(item.threshold)
    else
      item.threshold
    end
  end

  # --- Task Rail helpers ---------------------------------------------------

  # The position choice on the Shift panels, as wide as its longest title.
  # appearance-none: Chrome's customizable select, which daisyUI turns on, is
  # only as wide as the option picked, so it would grow and shrink with it.
  # High contrast drops the arrow daisyUI draws, so there the browser's own is back.
  def hq_position_select(form, attribute, positions, label: "Position")
    form.select attribute, positions,
                { label:, include_blank: "Select a position", required: true, width: "w-auto max-w-full" },
                { class: "appearance-none forced-colors:appearance-auto" }
  end

  # Period label from EVENT_PERIOD_ROWS for the current event period.
  def hq_event_period_label(event_info)
    key = event_info&.event_period&.to_sym
    EVENT_PERIOD_ROWS.find { |row| row[:key] == key }&.dig(:label) || "this event period"
  end

  # The spoken prompt at the top of a Task Rail panel ("Ask Dusty:" and the question).
  # Pass nil for prompt to render a standalone statement in the same size without a speaker.
  def hq_spoken_line(prompt, words, stop: false)
    tag.div(class: "mb-4") do
      safe_join([
        (tag.div("#{prompt}:", class: "text-stone-muted") if prompt.present?),
        tag.div(class: "text-xl font-semibold text-heading") do
          stop ? safe_join([fa_icon("ban", :solid, class: "icon-error", end: 2), words]) : words
        end
      ].compact)
    end
  end
end
