# frozen_string_literal: true

# A person's choice to keep the public voucher page (Voucher) from saying
# anything about them.
class AddPreventVoucherSharingToPerson < ActiveRecord::Migration[8.1]
  def change
    add_column :person, :prevent_voucher_sharing, :boolean, null: false, default: false
  end
end
