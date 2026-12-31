# frozen_string_literal: true

class AddTicketingLsdFinishedAtToPersonEvent < ActiveRecord::Migration[8.1]
  def change
    add_column :person_event, :ticketing_lsd_finished_at, :datetime, precision: nil, after: :ticketing_finished_at
  end
end
