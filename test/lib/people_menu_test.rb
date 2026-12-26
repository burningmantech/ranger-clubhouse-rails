# frozen_string_literal: true

require "test_helper"

# The People category, whose items admit different people.
#
# Worth its own test because both halves fail silently. The category gate has to
# be at least as wide as its widest item or the item never appears for anyone;
# widening it then hands every reader the whole category unless each item also
# carries its own gate.
class PeopleMenuTest < ActiveSupport::TestCase
  include TimesheetAdminTestHelper

  BULK_STATUS = "Bulk Change Status"
  BULK_LOOKUP = "Bulk Lookup"
  BY_LOCATION = "People by Location"
  LOCATION_MAP = "People Location Map"
  LEADERSHIP_LEDGER = "Leadership Ledger"
  UNIFIED_FLAGGING = "Unified Flagging"

  setup do
    Rails.cache.clear
    Current.reset
    ensure_role(Role::ADMIN, "Admin")
    ensure_role(Role::TRAINING_INTERFACE, "Trainer")
    ensure_role(Role::MENTOR_INTERFACE, "Mentor")
    ensure_role(Role::VC_INTERFACE, "VC")
    ensure_role(Role::EVENT_MANAGEMENT, "Event Management")
    ensure_role(Role::EVENT_MANAGEMENT_ON_PLAYA, "Event Management On Playa")
  end

  teardown do
    Current.reset
    Rails.cache.clear
  end

  # Resolved through the menu's own entry: a mistyped path symbol in the
  # definition is exactly what this guards.
  test "the location report's menu item leads to the report" do
    linkable = MegaMenu.linkable_items(Menus::MEGA_CATEGORIES)

    assert_equal "/people/people-by-location",
                 linkable.find { |_path, item| item[:title] == BY_LOCATION }&.first
  end

  test "the location map menu item leads to the report" do
    linkable = MegaMenu.linkable_items(Menus::MEGA_CATEGORIES)

    assert_equal "/people/location-map",
                 linkable.find { |_path, item| item[:title] == LOCATION_MAP }&.first
  end

  test "the bulk lookup menu item leads to the lookup page" do
    linkable = MegaMenu.linkable_items(Menus::MEGA_CATEGORIES)

    assert_equal "/people/bulk-lookup",
                 linkable.find { |_path, item| item[:title] == BULK_LOOKUP }&.first
  end

  test "the leadership ledger menu item leads to the ledger" do
    linkable = MegaMenu.linkable_items(Menus::MEGA_CATEGORIES)

    assert_equal "/people/leadership-ledger",
                 linkable.find { |_path, item| item[:title] == LEADERSHIP_LEDGER }&.first
  end

  test "the category itself carries no role gate" do
    assert_nil Menus::PEOPLE[:visible_if],
               "a category gate here would have to be a union of its items' gates, " \
               "which goes stale silently -- MegaMenu already hides an empty category"
  end

  # Read from the controllers so the menu cannot drift from their authorize_role
  # lists, which are what gate the page each item links to: an item gated more
  # tightly than its page hides it from its readers, and one gated more loosely
  # -- or not at all -- links to a redirect. The People sidebar builds from the
  # same items, so this covers it too. The location map has no such list: its
  # item and its page both ask PeopleLocationMapReport.viewable_by?.
  test "every item carries the gate its controller enforces" do
    MegaMenu.each_item(Menus::PEOPLE[:sections]) do |item|
      next if item[:title] == LOCATION_MAP

      route = Rails.application.routes.recognize_path(MegaMenu.resolve_path(item[:path]))
      controller = "#{route[:controller]}_controller".camelize.constantize

      assert_equal controller.authorized_roles.sort, item.dig(:visible_if, :roles).to_a.sort,
                   "#{item[:title]} is gated differently from #{controller.name}"
    end
  end

  # The positive half keeps the absence honest: with the category gone entirely
  # the list is empty and the negative assertion would pass for the wrong reason.
  test "a reader of the location report is not offered the admin-only pages" do
    titles = titles_for(Role::TRAINING_INTERFACE, person(:echelon_ranger))

    assert_includes titles, BY_LOCATION
    assert_includes titles, LOCATION_MAP
    assert_not_includes titles, BULK_STATUS
    assert_not_includes titles, BULK_LOOKUP
    assert_not_includes titles, UNIFIED_FLAGGING
  end

  test "every role that reaches the location map sees its item" do
    { Role::ADMIN => person(:active_ranger),
      Role::MENTOR_INTERFACE => person(:retired_ranger),
      Role::TRAINING_INTERFACE => person(:echelon_ranger),
      Role::VC_INTERFACE => person(:auditor_ranger) }.each do |role_id, holder|
      Current.reset

      assert_includes titles_for(role_id, holder), LOCATION_MAP, "role #{role_id} cannot see the menu item"
    end
  end

  test "a seasonal trainer sees nothing here" do
    holder = person(:inactive_ranger)
    grant_seasonal_trainer(holder)

    assert_empty titles_for(Role::TRAINING_INTERFACE_SEASONAL, holder)
  end

  test "an ART trainer sees the location map and nothing else here" do
    role_id = Role::ART_TRAINER_BASE | Position::GREEN_DOT_TRAINING
    ensure_role(role_id, "ART Green Dot Interface")

    assert_equal [LOCATION_MAP], titles_for(role_id, person(:inactive_ranger))
  end

  # An Event Management gate on the category used to hide all of these from an
  # Admin who did not also hold it, which is most of them.
  test "an admin sees the admin-only pages" do
    titles = titles_for(Role::ADMIN, person(:active_ranger))

    assert_includes titles, BULK_STATUS
    assert_includes titles, BULK_LOOKUP
    assert_includes titles, BY_LOCATION
    assert_includes titles, "Create Account"
    assert_includes titles, "People Search"
    assert_includes titles, "Languages Known"
    assert_includes titles, UNIFIED_FLAGGING
  end

  # Languages Known is the one page this role reads, and the category gate that
  # briefly lived here was its role -- so this was the only reader it did not
  # shut out, and the one case that kept the old gate looking harmless.
  test "event management sees Languages Known and Leadership Ledger and nothing else here" do
    titles = titles_for(Role::EVENT_MANAGEMENT, person(:auditor_ranger))

    assert_includes titles, "Languages Known"
    assert_includes titles, LEADERSHIP_LEDGER
    assert_not_includes titles, BULK_STATUS
    assert_not_includes titles, BY_LOCATION
    assert_not_includes titles, LOCATION_MAP
  end

  test "event management on playa sees Leadership Ledger when on-playa roles are enabled" do
    Setting.create!(name: Setting::EVENT_MANAGEMENT_ON_PLAYA_ENABLED, value: "true") unless Setting.exists?(name: Setting::EVENT_MANAGEMENT_ON_PLAYA_ENABLED)
    Setting.where(name: Setting::EVENT_MANAGEMENT_ON_PLAYA_ENABLED).update_all(value: "true")
    Rails.cache.clear

    titles = titles_for(Role::EVENT_MANAGEMENT_ON_PLAYA, person(:auditor_ranger))

    assert_includes titles, LEADERSHIP_LEDGER
    assert_not_includes titles, BULK_STATUS
    assert_not_includes titles, BY_LOCATION
  end

  # The category carries no gate of its own -- it disappears because every item
  # in it is hidden. That only holds while the items stay gated, so it is
  # asserted rather than assumed.
  test "a reader with none of the roles is offered no People category at all" do
    holder = person(:inactive_ranger)
    Current.person = holder
    Current.roles_manager = RoleManager.retrieve(holder)

    titles = MegaMenu.categories(person: holder, computed: {}).map { |entry| entry[:title] }

    assert_not_includes titles, "People"
  end

  private

  # Menu role rules read Current.has_role?, which answers from the roles manager
  # rather than from Current.person -- setting the person alone leaves every
  # gated item invisible and every assertion here vacuously green.
  def titles_for(role_id, holder)
    grant_role(holder, role_id)
    Current.person = holder
    Current.roles_manager = RoleManager.retrieve(holder)

    category = MegaMenu.categories(person: holder, computed: {})
                       .find { |entry| entry[:title] == "People" }
    return [] unless category

    category[:sections].flat_map { |section| section[:items].to_a.map { |item| item[:title] } }
  end
end
