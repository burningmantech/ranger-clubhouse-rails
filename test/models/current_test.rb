# frozen_string_literal: true

require "test_helper"

# Covers the viewer on-duty accessors added for the HQ Window port
# (Ember source: app/services/session.js updateOnDuty / onduty_position).
class CurrentTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers
  include EnvTestHelper

  setup do
    travel_to Time.zone.local(2026, 8, 30, 12, 0, 0)
    Current.reset
    @person = person(:active_ranger)
  end

  teardown do
    Current.reset
    travel_back
  end

  test "onduty_entry and onduty_position_subtype are nil without a person" do
    assert_nil Current.onduty_entry
    assert_nil Current.onduty_position_subtype
  end

  test "onduty_entry is nil when the person is not on duty" do
    Current.person = @person

    assert_nil Current.onduty_entry
    assert_nil Current.onduty_position_subtype
  end

  test "onduty_entry returns the open entry with position preloaded and is memoized" do
    position = create_position!("Mentor Shift", type: Position::TYPE_MENTORING)
    entry = create_open_entry!(@person, position)

    Current.person = @person

    found = Current.onduty_entry
    assert_equal entry.id, found.id
    assert found.association(:position).loaded?, "position should be preloaded"
    assert_equal "mentor", Current.onduty_position_subtype
    assert_same found, Current.onduty_entry, "repeated reads should return the memoized entry"
  end

  test "a closed entry does not count as on duty" do
    position = create_position!("Dusk Patrol")
    entry = create_open_entry!(@person, position)
    entry.update_column(:off_duty, Current.time)

    Current.person = @person

    assert_nil Current.onduty_entry
  end

  test "switching the person invalidates the memoized entry" do
    position = create_position!("Night Watch")
    create_open_entry!(@person, position)

    Current.person = @person
    assert_not_nil Current.onduty_entry

    Current.person = person(:auditor_ranger)
    assert_nil Current.onduty_entry
    assert_nil Current.onduty_position_subtype
  end

  test "reset clears the memoized entry" do
    position = create_position!("Dawn Patrol")
    entry = create_open_entry!(@person, position)

    Current.person = @person
    assert_not_nil Current.onduty_entry

    # Close the shift behind the memo's back, then reset: a fresh read must
    # hit the database again instead of serving the stale entry.
    entry.update_column(:off_duty, Current.time)
    Current.reset
    Current.person = @person

    assert_nil Current.onduty_entry
  end

  # A production-mode server is held like staging unless its label says exactly
  # Production (or Training in Groundhog Day mode, which holds it instead): a
  # lost or misspelled label fails closed. Development and test behave as before.
  {
    ["production", nil] => true,
    ["production", "production"] => true,
    ["production", "Prodution"] => true,
    ["production", "Development"] => true,
    ["production", "Staging"] => true,
    ["production", "Training"] => true,
    ["production", "Production"] => false,
    ["development", nil] => false,
    ["development", "Staging"] => true,
    ["test", nil] => false
  }.each do |(rails_env, label), held|
    test "a #{rails_env} server labelled #{label.inspect} is #{"not " unless held}held like staging" do
      with_rails_env(rails_env) do
        with_env("RANGER_CLUBHOUSE_ENVIRONMENT" => label, "RANGER_CLUBHOUSE_GROUNDHOG_DAY_TIME" => nil) do
          assert_equal held, Current.held_like_staging?
          assert_equal held, Current.copy_of_real_accounts?
        end
      end
    end
  end

  test "a production server labelled Training in Groundhog Day mode is a copy but not held like staging" do
    with_rails_env("production") do
      with_env("RANGER_CLUBHOUSE_ENVIRONMENT" => "Training",
               "RANGER_CLUBHOUSE_GROUNDHOG_DAY_TIME" => "2025-08-28 12:00:00") do
        assert_not Current.held_like_staging?
        assert Current.copy_of_real_accounts?
      end
    end
  end

  test "an unlabelled production-mode server holds texts and refuses Salesforce and Moodle writes" do
    with_rails_env("production") do
      with_env("RANGER_CLUBHOUSE_ENVIRONMENT" => nil) do
        assert Rbs.sms_held?
        assert_not SmsManagement.incoming_changes_allowed?
        assert_raises(SmsException) { SmsService.send(:refuse_on_staging!) }
      end
    end
  end

  test "a production server labelled Production sends" do
    with_rails_env("production") do
      with_env("RANGER_CLUBHOUSE_ENVIRONMENT" => "Production") do
        Setting.find!(Setting::BROADCAST_SMS_SANDBOX).update!(value: "false")

        assert_not Rbs.sms_held?
        assert SmsManagement.incoming_changes_allowed?
        assert_nil SmsService.send(:refuse_on_staging!)
      end
    end
  end

  private

  # Rails.env is process-wide, and the suite runs one test at a time.
  def with_rails_env(name)
    saved = Rails.env
    Rails.env = name
    yield
  ensure
    Rails.env = saved
  end

  def create_position!(title, **attrs)
    Position.create!({ title: title, active: true, no_training_required: true }.merge(attrs))
  end

  def create_open_entry!(person, position)
    entry = Timesheet.new(person_id: person.id, position_id: position.id, on_duty: Current.time - 2.hours)
    entry.save!(validate: false)
    entry
  end
end
