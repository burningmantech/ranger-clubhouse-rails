# frozen_string_literal: true

require "test_helper"

class Person::TicketsProvisionsControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include ActiveSupport::Testing::TimeHelpers
  include TimesheetAdminTestHelper

  setup do
    travel_to Time.zone.local(2026, 4, 16, 12, 0, 0)
    Rails.cache.clear
    Current.reset

    @target = person(:active_ranger)
    @ticketing_admin = person(:echelon_ranger)
    @viewer = person(:ranger_with_custom_gender)

    ensure_role(Role::EDIT_ACCESS_DOCS, "Edit Access Docs")
    ensure_role(Role::EVENT_MANAGEMENT, "Event Management")

    grant_role(@ticketing_admin, Role::EDIT_ACCESS_DOCS)
    grant_role(@viewer, Role::EVENT_MANAGEMENT)

    Current.person = @ticketing_admin
  end

  teardown do
    Current.reset
    travel_back
    Rails.cache.clear
  end

  test "ticketing admin sees the hub with documents and provisions" do
    sign_in_as(@ticketing_admin)

    get person_tickets_provisions_path(@target)

    assert_response :success
    assert_select "body", text: /Access Documents/
    assert_select "body", text: /RAD-#{access_document(:ar_spt).id}/
    assert_select "body", text: /RP-#{provision(:ar_meals).id}/
    # Unlike the BMID page, the provisions section stays expanded here.
    assert_select "#provisions details", count: 0
    assert_select "#provisions-collapsible-body"
  end

  test "the provisions summary counts shift radios and names radio groups" do
    # Nothing granted reads "none", not a zero or a dash.
    sign_in_as(@ticketing_admin)
    get person_tickets_provisions_path(@target)
    assert_select "#provisions p", text: /Additional Shift Radios:\s+none\s+·\s+Specialized Radios:\s+none/

    group = AssetGroup.create!(type: Asset::TYPE_RADIO, title: "Command Operations")
    Provision.create!(person: @target, type: Provision::RADIO_SHIFT, item_count: 2,
                      status: Provision::AVAILABLE, source_year: 2026)
    Provision.create!(person: @target, type: Provision::RADIO_GROUP, asset_group: group,
                      status: Provision::AVAILABLE, source_year: 2026)
    sign_in_as(@ticketing_admin)

    get person_tickets_provisions_path(@target)

    assert_select "#provisions p", text: /Additional Shift Radios:\s+2\s+·\s+Specialized Radios:\s+Command Operations/
  end

  # A radio group provision saved before the type carried a count has none.
  test "the provisions list reads a radio group provision with no count as one radio" do
    group = AssetGroup.create!(type: Asset::TYPE_RADIO, title: "Command Operations")
    Provision.create!(person: @target, type: Provision::RADIO_GROUP, asset_group: group,
                      status: Provision::AVAILABLE, source_year: 2026)
             .update_column(:item_count, nil)
    sign_in_as(@ticketing_admin)

    get person_tickets_provisions_path(@target)

    assert_select "td", text: /Specialized Radio: Command Operations\s+\(1 radio\)/
  end

  test "person-page user without the ticketing role is denied" do
    sign_in_as(@viewer)

    get person_tickets_provisions_path(@target)

    assert_redirected_to me_root_path
  end

  test "show all reveals expired documents hidden by default" do
    expired = AccessDocument.create!(
      person_id: @target.id,
      type: AccessDocument::SPT,
      status: AccessDocument::EXPIRED,
      source_year: 2020,
      expiry_date: "2021-09-15",
      delivery_method: AccessDocument::DELIVERY_NONE
    )
    sign_in_as(@ticketing_admin)

    get person_tickets_provisions_path(@target)
    assert_response :success
    assert_no_match "RAD-#{expired.id}", response.body

    get person_tickets_provisions_path(@target, documents: "all")
    assert_response :success
    assert_match "RAD-#{expired.id}", response.body
  end

  test "dashboard renders the view-as-person page without forms, /me/tickets links, or stamping a visit" do
    sign_in_as(@ticketing_admin)

    get person_tickets_provisions_dashboard_path(@target)

    assert_response :success
    assert_match "This is how the Me &gt; Tickets &amp; Stuff page appears", response.body
    assert_select "[role='heading']", text: /Ticketing Steps/
    assert_select "main form", count: 0
    assert_select "main a[href^='/me/tickets']", count: 0
    assert_select "main input[type='checkbox']", count: 0

    event = PersonEvent.find_by(person_id: @target.id, year: Time.zone.now.year)
    assert_nil event&.ticketing_last_visited_at
    assert_nil event&.ticketing_started_at
  end

  test "dashboard renders the finished overview for a member with a claimed Staff Credential" do
    access_document(:ar_staff_credential).update_columns(status: AccessDocument::CLAIMED)
    access_document(:ar_spt).update_columns(status: AccessDocument::BANKED)
    finish_ticketing_for(@target)
    sign_in_as(@ticketing_admin)

    get person_tickets_provisions_dashboard_path(@target)

    assert_response :success
    assert_match "Will Call at Staff Credentialing", response.body
    assert_match "Provisions don't go through Burning Man Ticketing.", response.body
    assert_select "main form", count: 0
    assert_select "main a[href^='/me/tickets']", count: 0
    assert_select "main a", text: /Change/, count: 0
  end

  test "dashboard renders the finished overview for a member with a claimed Special Price Ticket" do
    access_document(:ar_spt).update_columns(status: AccessDocument::CLAIMED, delivery_method: AccessDocument::DELIVERY_POSTAL)
    access_document(:ar_staff_credential).update_columns(status: AccessDocument::BANKED)
    finish_ticketing_for(@target)
    sign_in_as(@ticketing_admin)

    get person_tickets_provisions_dashboard_path(@target)

    assert_response :success
    assert_match "USPS Standard Mail", response.body
    assert_select "main form", count: 0
    assert_select "main a[href^='/me/tickets']", count: 0
  end

  test "dashboard renders the off-season overview" do
    setting(:ticketing_period).update!(value: TicketingInfo::PERIOD_OFF_SEASON)
    sign_in_as(@ticketing_admin)

    get person_tickets_provisions_dashboard_path(@target)

    assert_response :success
    assert_match "Nothing to Do Right Now", response.body
    assert_select "main li", text: /Staff Credential/
    assert_select "main form", count: 0
  end

  test "dashboard renders the announce overview" do
    setting(:ticketing_period).update!(value: TicketingInfo::PERIOD_ANNOUNCE)
    sign_in_as(@ticketing_admin)

    get person_tickets_provisions_dashboard_path(@target)

    assert_response :success
    # Both fixture tickets carry the current year as their source year, as one added by hand does.
    assert_select "h2", text: "You Earned 2 Tickets"
    assert_select "[role='heading']", text: /What You Have/
    assert_select "main li", text: /Staff Credential/
    assert_select "main form", count: 0
  end

  test "dashboard renders the closed-period overview" do
    setting(:ticketing_period).update!(value: TicketingInfo::PERIOD_CLOSED)
    sign_in_as(@ticketing_admin)

    get person_tickets_provisions_dashboard_path(@target)

    assert_response :success
    assert_match "Ranger Ticketing Is Closed", response.body
  end

  private

  def finish_ticketing_for(person)
    event = PersonEvent.first_or_new_for_person_year(person.id, Time.zone.now.year)
    event.ticketing_finished_at = Time.zone.now
    event.save!(validate: false)
  end
end
