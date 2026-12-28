# frozen_string_literal: true

require "test_helper"

class Person::AgreementsControllerTest < ActionDispatch::IntegrationTest
  include AgreementTestHelper
  include AuthenticationTestHelper
  include AuthorizationTestHelper
  include TimesheetAdminTestHelper
  include ActiveSupport::Testing::TimeHelpers

  setup do
    travel_to Time.zone.local(2026, 4, 16, 12, 0, 0)
    Rails.cache.clear
    Current.reset

    @target = person(:active_ranger)
    @admin = person(:auditor_ranger)
    @event_manager = person(:echelon_ranger)
    @viewer = person(:ranger_with_custom_gender)
    @past_year = Current.year - 1

    ensure_role(Role::ADMIN, "Admin")
    ensure_role(Role::EVENT_MANAGEMENT, "Event Management")
    ensure_role(Role::MENTOR_INTERFACE, "Mentor")

    grant_role(@admin, Role::ADMIN)
    grant_role(@event_manager, Role::EVENT_MANAGEMENT)
    grant_role(@viewer, Role::MENTOR_INTERFACE)

    PersonEvent.where(person_id: @target.id).delete_all
    PersonAgreement.where(person_id: @target.id).delete_all

    Agreements::DOCUMENTS.each_key do |tag|
      Document.create!(association_type: Document::TYPE_AGREEMENT, association_key: tag,
                       description: tag.titleize, body: "Body",
                       person_create_id: @admin.id, person_update_id: @admin.id)
    end

    # RoleManager kills all roles for EVENT_MANAGEMENT holders who have not
    # signed the Department NDA once the dept-nda document exists.
    record_agreement(@event_manager, Document::DEPT_NDA_TAG, year: Current.year)
    RoleManager.purge_person(@event_manager.id.to_s)
  end

  teardown do
    Current.reset
    travel_back
    Rails.cache.clear
  end

  test "admin sees table with one action button per agreement, confirm dialogs, badges, and disclosure card" do
    Setting.find_or_initialize_by(name: Setting::MOTOR_POOL_PROTOCOL_ENABLED).update!(value: "true")
    Setting.find_or_initialize_by(name: Setting::RADIO_CHECKOUT_AGREEMENT_ENABLED).update!(value: "false")
    Document.find_agreement(Document::SANDMAN_AFFIDAVIT_TAG).update!(description: "The Sandman Affidavit")
    record_agreement(@target, Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG,
                     signed_at: Time.zone.local(2025, 4, 2, 19, 30, 0),
                     signed_by_id: @target.id,
                     agreement_version: Time.zone.local(2025, 3, 3, 11, 5, 0))
    sign_in_as(@admin)

    get person_agreements_path(@target, year: Current.year)

    assert_response :success
    assert_select "body", text: /Do Not Sign Agreements on a Ranger's Behalf/
    assert_select "button[aria-controls=page-about]", text: /How This Page Works/
    assert_select "main input[type='checkbox']", count: 0
    assert_select "input[type='submit'][value='Save Agreements']", count: 0

    assert_select "th", text: "Action", count: 2
    assert_select "td[data-label='Status']", text: /Signed/
    assert_select "td[data-label='Status']", text: /Available to sign/
    assert_select "td[data-label='Status']", text: /Not available to sign/
    assert_select "th[scope='row']", text: /The Sandman Affidavit.*Hidden from Ranger/m

    # Delete Signature button for signed behavioral-standards
    delete_url = person_agreements_path(
      @target, year: Current.year, agreements: { Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG => "0" }
    )
    delete_link = css_select("a[href='#{delete_url}'][data-turbo-method='patch']").first
    assert_not_nil delete_link, "expected Delete Signature link for behavioral-standards"
    assert_equal "Delete Signature", delete_link.text.strip
    assert_includes delete_link["data-turbo-confirm"],
                    "Delete #{@target.callsign}&#39;s signature on the Behavioral Standards? This cannot be undone."
    assert_includes delete_link["data-turbo-confirm"], "btn-error"

    # Record Signature button for unsigned sandman-affidavit strips leading "The "
    record_url = person_agreements_path(
      @target, year: Current.year, agreements: { Document::SANDMAN_AFFIDAVIT_TAG => "1" }
    )
    record_link = css_select("a[href='#{record_url}'][data-turbo-method='patch']").first
    assert_not_nil record_link, "expected Record Signature link for sandman-affidavit"
    assert_equal "Record Signature", record_link.text.strip
    assert_includes record_link["data-turbo-confirm"],
                    "Record #{@target.callsign}&#39;s signature on the Sandman Affidavit? " \
                    "You will be shown as the person who signed it."
    assert_not_includes record_link["data-turbo-confirm"], "btn-error"
  end

  test "renders Self, Admin link, Deleted #id, and dashes for signer, date, and version" do
    deleted_id = Person.maximum(:id).to_i + 99_999
    record_agreement(@target, Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG,
                     signed_at: Time.zone.local(2025, 4, 2, 19, 30, 0),
                     signed_by_id: @target.id,
                     agreement_version: Time.zone.local(2025, 3, 3, 11, 5, 0))
    record_agreement(@target, Document::MOTORPOOL_POLICY_TAG,
                     year: Current.year,
                     signed_at: Time.zone.local(2026, 4, 10, 9, 15, 0),
                     signed_by_id: @admin.id,
                     agreement_version: Time.zone.local(2026, 3, 1, 10, 0, 0))
    record_agreement(@target, Document::RADIO_CHECKOUT_AGREEMENT_TAG,
                     year: Current.year,
                     signed_at: Time.zone.local(2026, 4, 11, 8, 0, 0),
                     signed_by_id: deleted_id,
                     agreement_version: nil)
    record_agreement(@target, Document::SANDMAN_AFFIDAVIT_TAG,
                     year: Current.year,
                     signed_at: nil,
                     signed_by_id: nil,
                     agreement_version: nil)
    sign_in_as(@admin)

    get person_agreements_path(@target, year: Current.year)

    assert_response :success

    assert_row_cells("Behavioral Standards",
                     signed_on: "Wed Apr 2, 2025 @ 19:30",
                     signed_by: "Self",
                     version: "Mar 3, 2025")
    assert_row_cells("Motorpool Policy",
                     signed_on: "Fri Apr 10, 2026 @ 09:15",
                     signed_by: @admin.callsign,
                     version: "Mar 1, 2026")
    assert_select "td[data-label='Signed By'] a[href=?]", person_path(@admin), text: @admin.callsign
    assert_row_cells("Radio Checkout Agreement",
                     signed_on: "Sat Apr 11, 2026 @ 08:00",
                     signed_by: "Deleted ##{deleted_id}",
                     version: "—")
    assert_row_cells("Sandman Affidavit",
                     signed_on: "—",
                     signed_by: "—",
                     version: "—")
    # Unsigned row prints dashes
    assert_row_cells("Personal Vehicle Agreement",
                     signed_on: "—",
                     signed_by: "—",
                     version: "—")
  end

  test "agreements are listed by title, whatever their case" do
    Document.find_agreement(Document::RADIO_CHECKOUT_AGREEMENT_TAG).update!(description: "equipment Checkout")
    sign_in_as(@admin)

    get person_agreements_path(@target, year: Current.year)

    titles = css_select("th[scope='row']").map { |cell| cell.xpath("text()").text.strip }
    assert_equal ["Dept Nda", "equipment Checkout", "Motorpool Policy", "Personal Vehicle Agreement",
                  "Sandman Affidavit", "Behavioral Standards"], titles
  end

  test "event manager gets a read-only table without Action column or hidden agreements" do
    sign_in_as(@event_manager)

    get person_agreements_path(@target, year: Current.year)

    assert_response :success
    assert_select "th", text: "Action", count: 0
    assert_select "a", text: /Record Signature|Delete Signature/, count: 0
    assert_select "th[scope='row']", text: /Sandman Affidavit/, count: 0
    assert_select "body", text: /Hidden from Ranger/, count: 0
    assert_select "body", text: /Do Not Sign Agreements/, count: 0
  end

  test "viewer without agreement access is denied" do
    sign_in_as(@viewer)

    get person_agreements_path(@target, year: Current.year)

    assert_redirected_to person_path(@target)
    assert_equal "Admin or Event Management role required to view agreements.", flash[:error]
  end

  test "past-year page shows Not signed badges and no Action column even for admin" do
    sign_in_as(@admin)

    get person_agreements_path(@target, year: @past_year)

    assert_response :success
    assert_select "th", text: "Action", count: 0
    assert_select "a", text: /Record Signature|Delete Signature/, count: 0
    assert_select "td[data-label='Status']", text: /Not signed/
    assert_select "td[data-label='Status']", text: /Available to sign/, count: 0
    assert_select "body", text: /Viewing a previous event year\./
  end

  test "admin records and deletes one signature per PATCH with audit logs and specific flashes" do
    sign_in_as(@admin)

    assert_difference -> { ActionLog.where(event: "agreement-signature", target_person_id: @target.id).count }, 1 do
      patch person_agreements_path(@target, year: Current.year), params: {
        agreements: { Document::MOTORPOOL_POLICY_TAG => "1" }
      }
    end

    assert_redirected_to person_agreements_path(@target, year: Current.year)
    assert_equal "Signature recorded.", flash[:success]
    row = PersonAgreement.find_by!(person_id: @target.id, agreement_tag: Document::MOTORPOOL_POLICY_TAG,
                                   year: Current.year)
    assert_equal @admin.id, row.signed_by_id

    assert_difference -> { ActionLog.where(event: "agreement-signature", target_person_id: @target.id).count }, 1 do
      patch person_agreements_path(@target, year: Current.year), params: {
        agreements: { Document::MOTORPOOL_POLICY_TAG => "0" }
      }
    end

    assert_redirected_to person_agreements_path(@target, year: Current.year)
    assert_equal "Signature deleted.", flash[:success]
    assert_not Agreements.did_sign_document?(@target, Document::MOTORPOOL_POLICY_TAG, year: Current.year)
  end

  test "PATCH for one agreement leaves another signature signed in the meantime alone" do
    sign_in_as(@admin)

    # Admin opens the page before the Ranger signs the behavioral agreement.
    get person_agreements_path(@target, year: Current.year)
    assert_response :success

    # Ranger signs behavioral-standards on their own.
    record_agreement(@target, Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG,
                     signed_at: Current.time, signed_by_id: @target.id)

    # Admin submits the single-agreement PATCH for motorpool-policy.
    patch person_agreements_path(@target, year: Current.year), params: {
      agreements: { Document::MOTORPOOL_POLICY_TAG => "1" }
    }

    assert Agreements.did_sign_document?(@target, Document::MOTORPOOL_POLICY_TAG, year: Current.year)
    assert Agreements.did_sign_document?(@target, Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG)
  end

  test "unknown tag, empty payload, or invalid value answers 400 and changes nothing" do
    record_agreement(@target, Document::MOTORPOOL_POLICY_TAG, year: Current.year)
    sign_in_as(@admin)

    patch person_agreements_path(@target, year: Current.year), params: {
      agreements: { "no-such-tag" => "1" }
    }
    assert_response :bad_request

    patch person_agreements_path(@target, year: Current.year), params: { agreements: {} }
    assert_response :bad_request

    assert_no_difference -> { ActionLog.where(event: "agreement-signature").count } do
      patch person_agreements_path(@target, year: Current.year), params: {
        agreements: { Document::MOTORPOOL_POLICY_TAG => "yes" }
      }
    end
    assert_response :bad_request
    assert Agreements.did_sign_document?(@target, Document::MOTORPOOL_POLICY_TAG, year: Current.year)
  end

  test "event manager cannot update agreements" do
    sign_in_as(@event_manager)

    patch person_agreements_path(@target, year: Current.year), params: {
      agreements: { Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG => "1" }
    }

    assert_redirected_to person_agreements_path(@target, year: Current.year)
    assert_equal "Admin permission required to update agreements.", flash[:error]
    assert_not Agreements.did_sign_document?(@target, Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG)
  end

  test "past-year update is rejected even for admin" do
    sign_in_as(@admin)

    patch person_agreements_path(@target, year: @past_year), params: {
      agreements: { Document::MOTORPOOL_POLICY_TAG => "1" }
    }

    assert_redirected_to person_agreements_path(@target, year: @past_year)
    assert_equal "Agreements may only be changed for the current year.", flash[:error]
    assert_not Agreements.did_sign_document?(@target, Document::MOTORPOOL_POLICY_TAG, year: @past_year)
  end

  test "year selector includes years known only from person_agreement and excludes lifetime year 0" do
    record_agreement(@target, Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG)
    record_agreement(@target, Document::MOTORPOOL_POLICY_TAG, year: 2023)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, year: 2022)
    sign_in_as(@admin)

    get person_agreements_path(@target, year: Current.year)

    assert_response :success
    assert_select "select[name='year'] option[value='2023']", minimum: 1
    assert_select "select[name='year'] option[value='2022']", minimum: 1
    assert_select "select[name='year'] option[value='0']", count: 0
  end

  test "page query count does not grow with the number of signed agreements" do
    sign_in_as(@admin)

    record_agreement(@target, Document::MOTORPOOL_POLICY_TAG, year: Current.year, signed_by_id: @admin.id)
    # Warm any one-time caches before counting.
    get person_agreements_path(@target, year: Current.year)
    queries_for_one = count_queries { get person_agreements_path(@target, year: Current.year) }

    record_agreement(@target, Document::RADIO_CHECKOUT_AGREEMENT_TAG, year: Current.year,
                     signed_by_id: @event_manager.id)
    record_agreement(@target, Document::SANDMAN_AFFIDAVIT_TAG, year: Current.year, signed_by_id: @viewer.id)
    record_agreement(@target, Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG, signed_by_id: @target.id)
    queries_for_four = count_queries { get person_agreements_path(@target, year: Current.year) }

    assert_equal queries_for_one, queries_for_four
  end

  private

  def assert_row_cells(title, signed_on:, signed_by:, version:)
    row = css_select("tbody tr").find { |tr| tr.at_css("th[scope='row']")&.text&.include?(title) }
    assert_not_nil row, "expected table row for #{title}"
    assert_equal signed_on, row.at_css("td[data-label='Signed On']").text.strip
    assert_equal signed_by, row.at_css("td[data-label='Signed By']").text.strip
    assert_equal version, row.at_css("td[data-label='Document Version']").text.strip
  end

  def count_queries(&)
    count = 0
    callback = lambda do |*, payload|
      next if payload[:name].in?(%w[SCHEMA TRANSACTION]) || payload[:cached]

      count += 1
    end
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record", &)
    count
  end
end
