# frozen_string_literal: true

class AddJoinDateToLeadershipMember < ActiveRecord::Migration[8.1]
  def change
    add_column :leadership_member, :join_date, :date, after: :team_name
  end
end
