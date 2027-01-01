# frozen_string_literal: true

require "test_helper"

class VehicleEligibilityTest < ActiveSupport::TestCase
  include AuthorizationTestHelper
  include CacheTestHelper

  # Arbitrary person id; the cached paths below short-circuit before any DB access.
  PID = 987_654

  test "cache_key is namespaced per person AND year" do
    assert_equal "person-vehicle-v3-5-2026", VehicleEligibility.cache_key(5, 2026)
  end

  # This file used to swap the store by redefining Rails.cache, which permanently
  # clobbered the real accessor and made every later `Rails.cache =` a no-op --
  # so whether another file's cache test passed depended on the run order.
  test "swapping the cache store leaves Rails.cache assignable afterwards" do
    original = Rails.cache
    with_cache_store { |store| assert_same store, Rails.cache }

    assert_same original, Rails.cache

    replacement = ActiveSupport::Cache::MemoryStore.new
    Rails.cache = replacement
    assert_same replacement, Rails.cache
  ensure
    Rails.cache = original
  end

  # The bug: the key omitted the year, so a result computed for one year was served for
  # another. With a per-year key, each year reads its own cached value.
  test "eligibility is cached per year, so one year does not poison another" do
    with_cache_store do |memory|
      memory.write("person-vehicle-v3-#{PID}-2025", true)
      memory.write("person-vehicle-v3-#{PID}-2026", false)

      assert_equal true, VehicleEligibility.is_person_eligible?(PID, 2025)
      assert_equal false, VehicleEligibility.is_person_eligible?(PID, 2026)
    end
  end

  test "purge_cache clears only the given year's entry" do
    with_cache_store do |memory|
      memory.write("person-vehicle-v3-#{PID}-2025", true)
      memory.write("person-vehicle-v3-#{PID}-2026", true)

      VehicleEligibility.purge_cache(PID, 2026)

      assert_nil memory.read("person-vehicle-v3-#{PID}-2026")
      assert_equal true, memory.read("person-vehicle-v3-#{PID}-2025")
    end
  end

  test "stale false under a legacy cache key does not hide a person with an authorization" do
    ranger = person(:active_ranger)
    PersonAuthorization.where(person_id: ranger.id).delete_all
    record_authorization(ranger, PersonAuthorization::MVR_ELIGIBLE)

    with_cache_store do |memory|
      memory.write("person-vehicle-#{ranger.id}-#{Current.year}", false)
      memory.write("person-vehicle-v2-#{ranger.id}-#{Current.year}", false)

      assert_equal true, VehicleEligibility.is_person_eligible?(ranger.id, Current.year)
    end
  end

  # MVRDeadline is admin-entered with no default. A blank or malformed value used
  # to raise ArgumentError out of Time.zone.parse, 500ing every signup for an
  # mvr_signup_eligible position and the whole vehicle dashboard.
  test "retrieve_mvr_deadline parses a configured MM-DD deadline" do
    with_mvr_deadline("08-01") do
      deadline, past = VehicleEligibility.retrieve_mvr_deadline

      assert_equal Current.year, deadline.year
      assert_equal 8, deadline.month
      assert_equal 1, deadline.day
      assert_includes [true, false], past
    end
  end

  test "retrieve_mvr_deadline reports no deadline when the setting is unset" do
    with_mvr_deadline(nil) do
      assert_equal [nil, false], VehicleEligibility.retrieve_mvr_deadline
    end
  end

  test "retrieve_mvr_deadline reports no deadline when the setting is blank" do
    with_mvr_deadline("") do
      assert_equal [nil, false], VehicleEligibility.retrieve_mvr_deadline
    end
  end

  # A deadline no one configured cannot have been missed — past must stay false,
  # or /me/vehicles raises a red "deadline passed" alarm over an empty date.
  test "retrieve_mvr_deadline reports no deadline when the setting is malformed" do
    with_mvr_deadline("not-a-date") do
      assert_equal [nil, false], VehicleEligibility.retrieve_mvr_deadline
    end
  end

  test "is_person_eligible? checks person_authorization in one query on a cache miss" do
    ranger = person(:active_ranger)
    PersonAuthorization.where(person_id: ranger.id).delete_all

    with_cache_store do
      assert_queries_count(1) do
        assert_equal false, VehicleEligibility.is_person_eligible?(ranger.id, Current.year)
      end

      record_authorization(ranger, PersonAuthorization::MVR_ELIGIBLE)
      VehicleEligibility.purge_cache(ranger.id, Current.year)

      assert_queries_count(1) do
        assert_equal true, VehicleEligibility.is_person_eligible?(ranger.id, Current.year)
      end
    end
  end

  test "held mvr_eligible and pvr_eligible positions are eligible without a sign-up, while mvr_signup_eligible requires one" do
    ranger = person(:echelon_ranger)
    PersonAuthorization.where(person_id: ranger.id).delete_all
    PersonPosition.where(person_id: ranger.id).delete_all
    PersonSlot.where(person_id: ranger.id).delete_all
    PersonTeam.where(person_id: ranger.id).delete_all

    mvr_pos = Position.create!(title: "Direct MVR", type: Position::TYPE_FRONTLINE, active: true, mvr_eligible: true)
    pvr_pos = Position.create!(title: "Direct PVR", type: Position::TYPE_FRONTLINE, active: true, pvr_eligible: true)
    signup_pos = Position.create!(title: "Signup MVR", type: Position::TYPE_FRONTLINE, active: true,
                                  mvr_signup_eligible: true)

    # Holding mvr_signup_eligible alone is NOT enough.
    PersonPosition.add_ids_to_person(ranger.id, [signup_pos.id], "grant")
    assert_not VehicleEligibility.is_mvr_eligible?(ranger.id, Current.year)

    # Holding mvr_eligible and pvr_eligible grants eligibility immediately with no sign-up.
    PersonPosition.add_ids_to_person(ranger.id, [mvr_pos.id, pvr_pos.id], "grant")
    assert VehicleEligibility.is_mvr_eligible?(ranger.id, Current.year)
    assert PersonAuthorization.exists?(person_id: ranger.id, year: Current.year,
                                       authorization_type: PersonAuthorization::PERSONAL_VEHICLE)
  end

  test "menu flag turns on and off with a team change and with an mvr_signup_eligible sign-up" do
    ranger = person(:echelon_ranger)
    PersonAuthorization.where(person_id: ranger.id).delete_all
    PersonTeam.where(person_id: ranger.id).delete_all
    PersonSlot.where(person_id: ranger.id).delete_all

    team = Team.create!(title: "Menu Team", type: Team::TYPE_TEAM, active: true, mvr_eligible: true)
    signup_pos = Position.create!(title: "Menu Driver", type: Position::TYPE_FRONTLINE, active: true,
                                  mvr_signup_eligible: true)
    slot = Slot.create!(position: signup_pos, begins: Time.zone.local(Current.year, 8, 25, 10, 0, 0),
                        ends: Time.zone.local(Current.year, 8, 25, 12, 0, 0), max: 5, active: true)
    store = Scheduling::ActiveRecordSlotStore.new

    with_cache_store do
      assert_equal false, VehicleEligibility.is_person_eligible?(ranger.id, Current.year)

      PersonTeam.add_person(team.id, ranger.id, "joined")
      assert_equal true, VehicleEligibility.is_person_eligible?(ranger.id, Current.year)

      PersonTeam.remove_person(team.id, ranger.id, "left")
      assert_equal false, VehicleEligibility.is_person_eligible?(ranger.id, Current.year)

      assert_equal Scheduling::STATUS_SUCCESS, store.insert_signup(ranger.id, slot.id, force: true)
      assert_equal true, VehicleEligibility.is_person_eligible?(ranger.id, Current.year)

      assert_equal Scheduling::STATUS_SUCCESS, store.delete_signup(ranger.id, slot.reload, reason: "dropped")
      assert_equal false, VehicleEligibility.is_person_eligible?(ranger.id, Current.year)
    end
  end

  private

  def with_mvr_deadline(value)
    setting = Setting.find_or_create_by(name: Setting::MVR_DEADLINE)
    original = setting.value
    setting.update!(value:)
    Rails.cache.clear
    yield
  ensure
    setting.update!(value: original)
    Rails.cache.clear
  end
end
