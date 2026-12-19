# frozen_string_literal: true

class AddEmailVerificationToProspectiveApplication < ActiveRecord::Migration[8.1]
  def change
    add_column :prospective_application, :email_verification_sent_at, :timestamp, null: true, default: nil
    add_index :prospective_application, [:year, :email]
  end
end
