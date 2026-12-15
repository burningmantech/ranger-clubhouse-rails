# frozen_string_literal: true

# Rows record who is on which team in a ledger year (a person who leaves and
# returns in one year has two). A row names either a Clubhouse account or a
# typed handle, and either a Clubhouse team or a typed team name.
class CreateLeadershipMember < ActiveRecord::Migration[8.1]
  def change
    create_table :leadership_member do |t|
      t.bigint :person_id
      t.string :handle
      t.string :email
      t.integer :year, null: false
      t.bigint :team_id, unsigned: true
      t.string :team_name
      t.column :role, "enum('member','ops-rep','emeritus','admin')", null: false, default: "member"
      t.date :start_date, null: false
      t.date :end_date
      t.boolean :year_round_contributor, null: false, default: false
      t.text :notes
      t.timestamps
      t.index [:year, :team_id]
      t.index :person_id
      t.index :team_id
    end
    add_foreign_key :leadership_member, :person
    add_foreign_key :leadership_member, :team
  end
end
