# frozen_string_literal: true

require "test_helper"

class PersonBannerTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers

  setup do
    travel_to Time.zone.local(2026, 6, 15, 12, 0, 0)
    Current.reset
  end

  teardown do
    Current.reset
    travel_back
  end

  # Time.local: the column holds the machine's wall clock, so these are the
  # digits YEAR(created_at) reads, whatever zone the test machine is in.
  test "active banners are the permanent ones and those created from midnight january 1 on" do
    holder = person(:alpha_ranger)
    banner = ->(is_permanent, at) { PersonBanner.create!(person: holder, message: "m", is_permanent:, created_at: at) }
    permanent = banner.(true, Time.local(2020, 5, 1, 12, 0, 0))
    new_year = banner.(false, Time.local(2026, 1, 1, 0, 0, 0))
    banner.(false, Time.local(2025, 12, 31, 23, 59, 59))

    active = PersonBanner.find_for_query(person_id: holder.id, active: true)

    assert_equal [permanent.id, new_year.id], active.map(&:id)
  end

  # Ruby's sort_by is not stable: one person's banners of one year keep the
  # query's order instead of reshuffling between loads.
  test "one person's banners of one year stay in the order they were created" do
    holder = person(:alpha_ranger)
    at = Time.local(2026, 5, 1, 12, 0, 0)
    ids = Array.new(20) { PersonBanner.create!(person: holder, message: "m", is_permanent: false, created_at: at).id }

    assert_equal ids, PersonBanner.find_for_query(person_id: holder.id).map(&:id)
  end
end
