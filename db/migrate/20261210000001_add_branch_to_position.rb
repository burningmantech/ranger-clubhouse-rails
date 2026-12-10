# frozen_string_literal: true

# Names the part of the Ranger organization a position belongs to; "none" means
# unassigned.
class AddBranchToPosition < ActiveRecord::Migration[8.1]
  def change
    add_column :position, :branch,
               "enum('none','Council','Ops Team','BPS','Communications','Intake','Logistics','Operations','Personnel')",
               null: false, default: "none"
  end
end
