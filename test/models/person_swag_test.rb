# frozen_string_literal: true

require "test_helper"

class PersonSwagTest < ActiveSupport::TestCase
  # Owner's ruling, 2026-12-31 (TR-MODELS-07): the records hold hundreds of
  # repeats, most of them a shirt earned again, so nothing refuses one.
  test "the same swag is recorded for a person again, in another year and in the same one" do
    person = person(:active_ranger)
    swag = swag(:tshirt_small)
    PersonSwag.create!(person:, swag:, year_issued: 2025, notes: "")

    assert PersonSwag.new(person:, swag:, year_issued: 2026, notes: "").save
    assert PersonSwag.new(person:, swag:, year_issued: 2026, notes: "").save

    assert_equal [2025, 2026, 2026], PersonSwag.where(person:, swag:).order(:year_issued, :id).pluck(:year_issued)
  end

  # Ruby's sort_by is not stable, so repeat issues of one item would come out
  # in a different order from one load to the next without the id.
  test "find_for_query lists repeat issues of one item in the order they were recorded" do
    person = person(:active_ranger)
    ids = Array.new(20) { PersonSwag.create!(person:, swag: swag(:tshirt_small), year_issued: 2026, notes: "").id }

    listed = PersonSwag.find_for_query(person_id: person.id).select { |row| ids.include?(row.id) }

    assert_equal ids, listed.map(&:id)
  end
end
