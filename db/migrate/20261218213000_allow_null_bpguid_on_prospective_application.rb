# frozen_string_literal: true

# Applications submitted outside Salesforce carry no BPGUID; store NULL rather
# than "" so missing values never compare equal.
class AllowNullBpguidOnProspectiveApplication < ActiveRecord::Migration[8.1]
  class MigrationApplication < ActiveRecord::Base
    self.table_name = "prospective_application"
  end

  def up
    change_column_null :prospective_application, :bpguid, true
    MigrationApplication.where(bpguid: "").update_all(bpguid: nil)
  end

  def down
    MigrationApplication.where(bpguid: nil).update_all(bpguid: "")
    change_column_null :prospective_application, :bpguid, false
  end
end
