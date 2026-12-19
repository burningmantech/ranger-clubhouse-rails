# frozen_string_literal: true

# View helpers for the auditor registration page.
module RegisterHelper
  # The three things a reader is asked for, in order, and which step of the
  # page belongs to each. Steps not listed here -- the closed notice and the
  # finished account -- show no progress at all.
  REGISTER_STEP_TITLES = [
    "Why are you here?",
    "Before you register",
    "Your details"
  ].freeze

  REGISTER_STEP_POSITIONS = {
    "intent" => 0,
    "volunteer" => 1,
    "acknowledge" => 1,
    "form" => 2
  }.freeze

  # Shows how far along the page a reader is. Delegates to the shared step_chips
  # helper so /register and /volunteer share the same markup.
  def register_step_chips(step)
    step_chips(REGISTER_STEP_TITLES, current: REGISTER_STEP_POSITIONS[step], label: "Registration progress")
  end
end
