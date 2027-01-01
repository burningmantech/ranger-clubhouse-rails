# frozen_string_literal: true

require "test_helper"

class Admin::SettingsControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TimesheetAdminTestHelper

  setup do
    admin = person(:auditor_ranger)
    ensure_role(Role::ADMIN, "Admin")
    grant_role(admin, Role::ADMIN)
    sign_in_as(admin)
  end

  test "the list shows every setting once, under its group, sorted by title" do
    get admin_settings_path

    assert_response :success
    assert_equal Setting::GROUPS.values.sort, css_select("section[id^=settings-] [role=heading]").map { |title| title.text.strip }
    assert_select "section[id^=settings-] tbody tr", Setting::DESCRIPTIONS.size
    assert_select "#settings-provisions tbody tr", text: /MealHalfPogEnabled/
    assert_select "tr#setting-MealHalfPogEnabled td:first-child",
                  text: /MealHalfPogEnabled\s+#{Regexp.escape(Setting::DESCRIPTIONS[Setting::MEAL_HALF_POG_ENABLED][:description])}/
    assert_select "a[href='#settings-setup-access-passes']", text: "Setup Access Passes"
  end

  test "a filter leaves out the groups with no match" do
    get admin_settings_path(filter: "moodle")

    assert_select "section[id^=settings-]", 1
    assert_select "#settings-online-course tbody tr", 4
    assert_select "a[href^='#settings-']", 0

    get admin_settings_path(filter: "nosuchsetting")

    assert_select "section[id^=settings-]", 0
    assert_includes response.body, "No settings matched the current filter."
  end

  test "saving a setting returns to its row in the list" do
    name = Setting::TICKETING_PERIOD
    patch admin_setting_path(name), params: { filter: "", setting: { value: "closed" } }
    follow_redirect!

    assert_select "[data-controller=scroll-to-element][data-scroll-to-element-behavior-value=auto][data-scroll-to-element-id-value=?]",
                    "setting-#{name}"
    assert_select "tr#setting-#{name}", text: /closed/
  end

  test "the list scrolls to nothing for a setting it does not show" do
    [{ setting: "NoSuchSetting" }, { setting: [Setting::MEAL_HALF_POG_ENABLED] }, { filter: "moodle", setting: Setting::MEAL_HALF_POG_ENABLED }].each do |query|
      get admin_settings_path(query)

      assert_response :success
      assert_select "[data-controller=scroll-to-element]", 0
    end
  end

  # A setting nobody has saved yet is a new record, and its edit form used to
  # POST to a route that does not exist, so the value was never stored.
  test "saving a setting with no row yet stores it" do
    name = Setting::BROADCAST_MAIL_TEST_ADDRESS
    assert_not Setting.exists?(name:)

    get edit_admin_setting_path(name, filter: "mailtest")
    assert_select "form[action=?] input[name=_method][value=patch]", admin_setting_path(name)

    patch admin_setting_path(name), params: { filter: "mailtest", setting: { value: "test+?@example.com" } }

    assert_redirected_to admin_settings_path(filter: "mailtest", setting: name)
    assert_equal "test+?@example.com", Setting.find_by!(name:).value
  end

  # Both refusals used to put their message in the list's query string, where
  # nothing reads it, rather than in the flash.
  test "an unknown setting returns to the list, which says why" do
    get edit_admin_setting_path("NoSuchSetting")

    assert_redirected_to admin_settings_path
    follow_redirect!
    assert_select "[data-controller=toast]", text: /Setting not found\./
  end

  test "a credential setting is refused to an Admin who is not a Tech Ninja" do
    name = Setting::GEMINI_API_KEY

    assert_no_changes -> { Setting.find_by(name:)&.value } do
      patch admin_setting_path(name), params: { setting: { value: "not-a-key" } }
    end

    assert_redirected_to admin_settings_path
    assert_equal "You are not authorized to access that setting.", flash[:error]
  end

  test "TwilioMessagingServiceId is a credential, hidden and refused without Tech Ninja as the other Twilio settings are" do
    name = Setting::TWILIO_MESSAGING_SERVICE_ID
    Setting.find_or_initialize_by(name:).update!(value: "MG0123456789abcdef0123456789abcdef")

    get admin_settings_path(filter: "twilio")

    assert_select "tbody tr", 4
    assert_select "tbody tr", text: /#{name}.*Hidden.*No access/m
    assert_not_includes response.body, "MG0123456789abcdef0123456789abcdef"

    get edit_admin_setting_path(name)

    assert_response :redirect
    assert_equal admin_settings_path, URI(response.location).path
  end
  # The Daily Report prints data["value"] as old -> new.
  test "saving a setting writes the setting-update row the Daily Report reads" do
    name = Setting::TICKETING_PERIOD
    Setting.find_or_initialize_by(name:).update!(value: "offseason")

    assert_difference -> { ActionLog.where(event: "setting-update").count }, 1 do
      patch admin_setting_path(name), params: { setting: { value: "closed" } }
    end

    log = ActionLog.where(event: "setting-update").last
    assert_equal({ "name" => name, "value" => %w[offseason closed] }, log.data)
    assert_equal person(:auditor_ranger).id, log.person_id

    assert_no_difference -> { ActionLog.where(event: "setting-update").count } do
      patch admin_setting_path(name), params: { setting: { value: "closed" } }
    end
  end

  test "a credential's change is logged without its values, and may be cleared" do
    ensure_role(Role::TECH_NINJA, "Tech Ninja")
    grant_role(person(:auditor_ranger), Role::TECH_NINJA)
    name = Setting::GEMINI_API_KEY
    Setting.find_or_initialize_by(name:).update!(value: "old-secret-key")

    patch admin_setting_path(name), params: { setting: { value: "" } }

    assert_redirected_to admin_settings_path(setting: name)
    log = ActionLog.where(event: "setting-update").last
    assert_equal({ "name" => name, "value" => ["[redacted]", "[redacted]"] }, log.data)
  end

  # A date setting's value becomes an access date on passes, so it holds a day, never a time.
  test "a date setting is edited with a date field and refuses text that is not a date" do
    name = Setting::TAS_DEFAULT_SAP_DATE

    get edit_admin_setting_path(name)
    assert_select "input[type=date][name=?]", "setting[value]"

    assert_no_changes -> { Setting.find_by(name:)&.value } do
      patch admin_setting_path(name), params: { setting: { value: "Aug 20" } }
    end

    assert_response :unprocessable_entity
    assert_includes response.body, "The value must be a date, such as 2027-08-20."
  end

  test "a date setting stored with a time part shows its date, and saving it as shown keeps the date" do
    name = Setting::TAS_DEFAULT_SAP_DATE
    Setting.where(name:).delete_all
    Setting.new(name:, value: "2026-08-30 00:00:00").save!(validate: false) # as an older row was stored

    get edit_admin_setting_path(name)
    assert_select "input[type=date][name=?][value=?]", "setting[value]", "2026-08-30"

    value = css_select("input[name='setting[value]']").first["value"]
    patch admin_setting_path(name), params: { setting: { value: } }

    assert_redirected_to admin_settings_path(setting: name)
    assert_equal "2026-08-30", Setting.find_by!(name:).value
  end
end
