# frozen_string_literal: true

# The Ranger branch a team belongs to; "none" for a team in no branch.
class AddBranchToTeam < ActiveRecord::Migration[8.1]
  def change
    add_column :team, :branch,
               "enum('none','Council','Ops Team','BPS','Communications','Intake','Logistics','Operations','Personnel')",
               default: "none", null: false
  end
end
