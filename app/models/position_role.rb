# frozen_string_literal: true

class PositionRole < ApplicationRecord
  self.table_name = "position_role"
  self.primary_key = [:position_id, :role_id]

  belongs_to :position
  belongs_to :role

  class << self
    # Find all rows for the given position
    def find_all_for_position(position_id)
      where(position_id:)
    end

    # Add a role to a position
    def add(position_id, role_id, reason = nil)
      return if exists?(position_id:, role_id:)

      create!(position_id:, role_id:)
      RoleManager.purge_all
      ActionLog.record(Current.person, "position-role-add", reason, { position_id:, role_id: })
    rescue ActiveRecord::RecordNotUnique
      # Another request granted the same role after the check: already done.
      nil
    end

    # Remove a role from a position
    def remove(position_id, role_id, reason = nil)
      where(position_id:, role_id:).delete_all
      RoleManager.purge_all
      ActionLog.record(Current.person, "position-role-remove", reason, { position_id:, role_id: })
    end
  end
end
