# frozen_string_literal: true

# TR-MODELS-07: the model refuses a second shift type with the same title, and
# nothing refused two saved at the same moment. The column's collation ignores
# case and trailing spaces, as the model's rule does.
class AddUniqueTitleIndexToShiftCoverageGroup < ActiveRecord::Migration[8.1]
  def change
    add_index :shift_coverage_group, :title, unique: true, if_not_exists: true
  end
end
