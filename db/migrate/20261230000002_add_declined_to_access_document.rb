# frozen_string_literal: true

class AddDeclinedToAccessDocument < ActiveRecord::Migration[8.1]
  def change
    add_column :access_document, :declined, :boolean, default: false, null: false, after: :status
  end
end
