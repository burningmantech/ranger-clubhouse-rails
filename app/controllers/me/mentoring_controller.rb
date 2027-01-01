# frozen_string_literal: true

class Me::MentoringController < ApplicationController
  include MentorHelper
  include MentoringConcern
  layout "me"

  # Rangers only, the menu item's rule (owner's ruling, 2026-12-31).
  authorize_status Person::ACTIVE_STATUSES
end
