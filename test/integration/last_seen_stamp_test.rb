# frozen_string_literal: true

require "test_helper"

# ApplicationController#stamp_last_seen writes person.last_seen_at at most once
# every five minutes, so a page and the frames it loads do not each write the row.
class LastSeenStampTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper

  setup do
    @person = person(:active_ranger)
    sign_in_as(@person)
  end

  def person_updates(&)
    queries = []
    callback = ->(*, payload) { queries << payload[:sql] if payload[:sql].match?(/\AUPDATE `person` SET `person`.`last_seen_at`/) }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record", &)
    queries
  end

  test "a request stamps a never-seen person and a stale stamp" do
    travel_to Time.zone.local(2026, 7, 1, 12) do
      @person.update_columns(last_seen_at: nil)
      assert_equal 1, person_updates { get me_root_url }.size
      assert_equal Time.zone.local(2026, 7, 1, 12), @person.reload.last_seen_at

      @person.update_columns(last_seen_at: 6.minutes.ago)
      get me_root_url
      assert_equal Time.zone.local(2026, 7, 1, 12), @person.reload.last_seen_at
    end
  end

  test "requests within five minutes of the stamp write no row" do
    travel_to Time.zone.local(2026, 7, 1, 12) do
      @person.update_columns(last_seen_at: 4.minutes.ago)

      # Before the guard, each of these wrote the person row once.
      updates = person_updates { 2.times { get me_root_url } }

      assert_empty updates
      assert_equal 4.minutes.ago, @person.reload.last_seen_at
    end
  end

  # A Groundhog Day clock can sit behind a stamp written by real time: the
  # stamp is rewritten, not left in the future.
  test "a stamp later than the present is rewritten" do
    travel_to Time.zone.local(2026, 7, 1, 12) do
      @person.update_columns(last_seen_at: 1.day.from_now)
      get me_root_url
      assert_equal Time.zone.local(2026, 7, 1, 12), @person.reload.last_seen_at
    end
  end
end
