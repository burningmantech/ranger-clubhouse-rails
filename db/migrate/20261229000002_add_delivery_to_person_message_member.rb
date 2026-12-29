# frozen_string_literal: true

# Records when an HQ volunteer hands a message to a Ranger in person, apart from
# whether the Ranger has read it. Empty columns mean the thread has not been
# delivered yet.
class AddDeliveryToPersonMessageMember < ActiveRecord::Migration[8.1]
  def change
    change_table :person_message_member, bulk: true do |t|
      t.integer :last_delivered_message_id
      t.datetime :delivered_at, precision: nil
      t.bigint :delivered_by_person_id
    end
  end
end
