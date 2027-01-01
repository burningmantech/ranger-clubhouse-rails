# frozen_string_literal: true

class Me::DirectoryController < ApplicationController
  layout "me"

  # The menu's rule: rangers and Echelon.
  authorize_status [*Person::ACTIVE_STATUSES, Person::ECHELON]

  def index
    @teams = DirectoryReport.execute
    @scroll_to_teams = @teams.map do |team|
      OpenStruct.new(id: "team-#{team.id}", title: team.title)
    end
  end
end
