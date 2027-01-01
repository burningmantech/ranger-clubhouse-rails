# frozen_string_literal: true

class Me::AwardsController < ApplicationController
  layout "me"

  # The menu's rule: rangers and Echelon.
  authorize_status [*Person::ACTIVE_STATUSES, Person::ECHELON]

  def index
    all_awards = PersonAward.retrieve_for_person(current_user.id)
    @teams = all_awards[:teams]
    @positions = all_awards[:positions]
    @special = all_awards[:special]
  end
end
