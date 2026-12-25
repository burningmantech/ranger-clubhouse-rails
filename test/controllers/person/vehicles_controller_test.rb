# frozen_string_literal: true

require "test_helper"

# rubocop:disable Metrics/ClassLength
class Person::VehiclesControllerTest < ActionDispatch::IntegrationTest
  include AgreementTestHelper
  include AuthenticationTestHelper
  include AuthorizationTestHelper
  include ActiveSupport::Testing::TimeHelpers

  setup do
    travel_to Time.zone.local(2026, 4, 16, 12, 0, 0)
    Rails.cache.clear
    Current.reset

    @target = person(:active_ranger)
    @admin = person(:auditor_ranger)
    @vehicle_manager = person(:echelon_ranger)
    @viewer = person(:ranger_with_custom_gender)
    @past_year = Current.year - 1

    ensure_role(Role::ADMIN, "Admin")
    ensure_role(Role::VEHICLE_MANAGEMENT, "Vehicle Management")
    ensure_role(Role::MENTOR_INTERFACE, "Mentor")
    ensure_role(Role::EVENT_MANAGEMENT, "Event Management")

    grant_role(@admin, Role::ADMIN)
    grant_role(@vehicle_manager, Role::EVENT_MANAGEMENT)
    grant_role(@vehicle_manager, Role::VEHICLE_MANAGEMENT)
    grant_role(@viewer, Role::MENTOR_INTERFACE)

    Current.person = @admin
    PersonEvent.where(person_id: @target.id).delete_all
    PersonAgreement.where(person_id: @target.id).delete_all
    PersonAuthorization.where(person_id: @target.id).delete_all
    @target.update!(vehicle_blacklisted: false)
  end

  teardown do
    Current.reset
    travel_back
    Rails.cache.clear
  end

  test "admin current-year page shows authorizations table, dashboard steps form, agreements, and blacklist" do
    record_agreement(@target, Document::MOTORPOOL_POLICY_TAG, year: Current.year)
    sign_in_as(@admin)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    assert_select "body", text: /Driving Privileges/i
    assert_select "details summary", text: /How This Page Works/
    assert_select "details", text: /valid Burning Man driving permit/
    assert_select "details", text: /sign-up-eligible position/

    assert_select "input[name='person_event[org_vehicle_insurance]']", count: 0
    assert_select "input[name='person_event[mvr_eligible]']", count: 0
    assert_select "input[name='person_event[may_request_stickers]']", count: 0
    assert_select "input[type='submit'][value='Save MVR Flags']", count: 0
    assert_select "input[type='submit'][value='Save PVR Flags']", count: 0

    assert_equal [
      ["Motor Vehicle Record Approved", "Not authorized", "—", "—", "Authorize"],
      ["May Submit a Motor Vehicle Record Request", "Not authorized", "—", "—", "Authorize"],
      ["May Submit a Personal Vehicle Request", "Not authorized", "—", "—", "Authorize"]
    ], authorization_rows

    assert_select "input[name='person_event[ignore_mvr]'][type='checkbox']", count: 1
    assert_select "input[name='person_event[ignore_pvr]'][type='checkbox']", count: 1
    assert_select "input[type='submit'][value='Save Dashboard Steps']", count: 1
    assert_select "input[name='person[vehicle_blacklisted]'][type='checkbox']", count: 1
    assert_select "input[type='submit'][value='Save Blacklist']", count: 1

    assert_select "main", text: /#{Current.year} Vehicle Agreements/
    assert_equal [["Personal Vehicle Agreement", "Not signed", "—", "—"],
                  ["Vehicle Use Protocol", "Signed", "—", "—"]], agreement_rows
    assert_select "a[href=?]", person_agreements_path(@target, year: Current.year), text: "View Agreements"
  end

  test "renders every source, Self, Automatic, authorizer link, deleted authorizer, deleted sources, and dashes" do
    deleted_person_id = Person.maximum(:id).to_i + 99_999
    deleted_team_id = Team.maximum(:id).to_i + 99_999
    deleted_position_id = Position.maximum(:id).to_i + 99_999
    deleted_slot_id = Slot.maximum(:id).to_i + 99_999

    team = teams(:khaki_team)
    position = positions(:khaki_supervisor)
    slot = Slot.create!(position: positions(:ood_position),
                        begins: Time.zone.local(2026, 8, 26, 18, 45, 0),
                        ends: Time.zone.local(2026, 8, 26, 22, 45, 0),
                        max: 10, active: true)

    # ORG_VEHICLE_INSURANCE: automatic (no person => Automatic) + manual (no who/when => dashes)
    record_authorization(@target, PersonAuthorization::ORG_VEHICLE_INSURANCE,
                         thru: PersonAuthorization::AUTOMATIC,
                         authorized_at: Time.zone.local(2026, 4, 1, 8, 0, 0),
                         authorized_by_id: nil)
    record_authorization(@target, PersonAuthorization::ORG_VEHICLE_INSURANCE,
                         thru: PersonAuthorization::MANUAL,
                         authorized_at: nil,
                         authorized_by_id: nil)

    # MVR_ELIGIBLE: manual (by admin), team (Self), deleted team (Automatic), position (deleted person),
    # signup (Automatic), deleted signup (Automatic)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE,
                         thru: PersonAuthorization::MANUAL,
                         authorized_at: Time.zone.local(2026, 4, 2, 10, 15, 0),
                         authorized_by_id: @admin.id)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: team.id,
                         authorized_at: Time.zone.local(2026, 4, 3, 11, 0, 0),
                         authorized_by_id: @target.id)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: deleted_team_id,
                         authorized_at: Time.zone.local(2026, 4, 4, 12, 0, 0),
                         authorized_by_id: nil)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE,
                         thru: PersonAuthorization::THRU_POSITION, entity_id: position.id,
                         authorized_at: Time.zone.local(2026, 4, 5, 13, 0, 0),
                         authorized_by_id: deleted_person_id)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE,
                         thru: PersonAuthorization::THRU_SIGNUP, entity_id: slot.id,
                         authorized_at: Time.zone.local(2026, 4, 6, 14, 0, 0),
                         authorized_by_id: nil)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE,
                         thru: PersonAuthorization::THRU_SIGNUP, entity_id: deleted_slot_id,
                         authorized_at: Time.zone.local(2026, 4, 7, 15, 0, 0),
                         authorized_by_id: nil)

    # PERSONAL_VEHICLE: deleted position only (no Authorize button, no Delete button)
    record_authorization(@target, PersonAuthorization::PERSONAL_VEHICLE,
                         thru: PersonAuthorization::THRU_POSITION, entity_id: deleted_position_id,
                         authorized_at: Time.zone.local(2026, 4, 8, 16, 0, 0),
                         authorized_by_id: nil)

    sign_in_as(@admin)
    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    expected = [
      ["Motor Vehicle Record Approved", "Manual", "—", "—", "Delete Authorization"],
      ["Motor Vehicle Record Approved", "Automatic import", "Wed Apr 1, 2026 @ 08:00", "Automatic", ""],
      ["May Submit a Motor Vehicle Record Request", "Manual", "Thu Apr 2, 2026 @ 10:15", @admin.callsign,
       "Delete Authorization"],
      ["May Submit a Motor Vehicle Record Request", "Team: #{team.title}", "Fri Apr 3, 2026 @ 11:00", "Self", ""],
      ["May Submit a Motor Vehicle Record Request", "Team ##{deleted_team_id}", "Sat Apr 4, 2026 @ 12:00",
       "Automatic", ""],
      ["May Submit a Motor Vehicle Record Request", "Position: #{position.title}", "Sun Apr 5, 2026 @ 13:00",
       "Deleted ##{deleted_person_id}", ""],
      ["May Submit a Motor Vehicle Record Request", "Sign-up: #{positions(:ood_position).title}, Wed Aug 26 @ 18:45",
       "Mon Apr 6, 2026 @ 14:00", "Automatic", ""],
      ["May Submit a Motor Vehicle Record Request", "Sign-up ##{deleted_slot_id}", "Tue Apr 7, 2026 @ 15:00",
       "Automatic", ""],
      ["May Submit a Personal Vehicle Request", "Position ##{deleted_position_id}", "Wed Apr 8, 2026 @ 16:00",
       "Automatic", ""]
    ]
    assert_equal expected, authorization_rows
    assert_select "td[data-label='Authorized By'] a[href=?]", person_path(@admin), text: @admin.callsign
  end

  test "manual plus team on one type warns that it stays authorized through the team on delete confirm" do
    team = teams(:khaki_team)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, thru: PersonAuthorization::MANUAL,
                         authorized_by_id: @admin.id)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, thru: PersonAuthorization::THRU_TEAM,
                         entity_id: team.id)
    record_authorization(@target, PersonAuthorization::PERSONAL_VEHICLE, thru: PersonAuthorization::MANUAL,
                         authorized_by_id: @admin.id)
    sign_in_as(@admin)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    mvr_delete_url = update_authorization_person_vehicles_path(
      @target, year: Current.year, authorizations: { PersonAuthorization::MVR_ELIGIBLE => "0" }
    )
    mvr_delete = css_select("a[href='#{mvr_delete_url}'][data-turbo-method='patch']").first
    assert_not_nil mvr_delete
    assert_equal "Delete Authorization", mvr_delete.text.strip
    assert_includes mvr_delete["data-turbo-confirm"],
                    "Delete #{@target.callsign}&#39;s May Submit a Motor Vehicle Record Request authorization? " \
                    "This cannot be undone. It stays authorized through Team: #{team.title}."
    assert_includes mvr_delete["data-turbo-confirm"], "btn-error"

    pvr_delete_url = update_authorization_person_vehicles_path(
      @target, year: Current.year, authorizations: { PersonAuthorization::PERSONAL_VEHICLE => "0" }
    )
    pvr_delete = css_select("a[href='#{pvr_delete_url}'][data-turbo-method='patch']").first
    assert_not_nil pvr_delete
    assert_includes pvr_delete["data-turbo-confirm"],
                    "Delete #{@target.callsign}&#39;s May Submit a Personal Vehicle Request authorization? " \
                    "This cannot be undone."
    assert_not_includes pvr_delete["data-turbo-confirm"], "stays authorized"

    # Deleting the manual row leaves the team row intact.
    patch update_authorization_person_vehicles_path(@target, year: Current.year), params: {
      authorizations: { PersonAuthorization::MVR_ELIGIBLE => "0" }
    }
    assert_redirected_to person_vehicles_path(@target, year: Current.year)
    assert_not PersonAuthorization.exists?(person_id: @target.id, year: Current.year,
                                           authorization_type: PersonAuthorization::MVR_ELIGIBLE,
                                           authorized_thru: PersonAuthorization::MANUAL)
    assert PersonAuthorization.exists?(person_id: @target.id, year: Current.year,
                                       authorization_type: PersonAuthorization::MVR_ELIGIBLE,
                                       authorized_thru: PersonAuthorization::THRU_TEAM, entity_id: team.id)
  end

  test "page query count does not grow with the number of authorization rows" do
    sign_in_as(@admin)

    slot_a = Slot.create!(position: positions(:ood_position),
                          begins: Time.zone.local(2026, 8, 26, 18, 0, 0),
                          ends: Time.zone.local(2026, 8, 26, 22, 0, 0),
                          max: 10, active: true)
    slot_b = Slot.create!(position: positions(:khaki_supervisor),
                          begins: Time.zone.local(2026, 8, 27, 18, 0, 0),
                          ends: Time.zone.local(2026, 8, 27, 22, 0, 0),
                          max: 10, active: true)

    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, thru: PersonAuthorization::THRU_TEAM,
                         entity_id: teams(:khaki_team).id, authorized_by_id: @admin.id)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, thru: PersonAuthorization::THRU_POSITION,
                         entity_id: positions(:khaki_supervisor).id, authorized_by_id: @admin.id)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, thru: PersonAuthorization::THRU_SIGNUP,
                         entity_id: slot_a.id, authorized_by_id: @admin.id)

    # Warm any one-time caches before counting.
    get person_vehicles_path(@target, year: Current.year)
    queries_for_three = count_queries { get person_vehicles_path(@target, year: Current.year) }

    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, thru: PersonAuthorization::THRU_TEAM,
                         entity_id: teams(:green_dot_cadre).id, authorized_by_id: @vehicle_manager.id)
    record_authorization(@target, PersonAuthorization::PERSONAL_VEHICLE, thru: PersonAuthorization::THRU_POSITION,
                         entity_id: positions(:ood_position).id, authorized_by_id: @viewer.id)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, thru: PersonAuthorization::THRU_SIGNUP,
                         entity_id: slot_b.id, authorized_by_id: @target.id)
    record_authorization(@target, PersonAuthorization::ORG_VEHICLE_INSURANCE, thru: PersonAuthorization::MANUAL,
                         authorized_by_id: @admin.id)

    queries_for_seven = count_queries { get person_vehicles_path(@target, year: Current.year) }

    assert_equal queries_for_three, queries_for_seven
  end

  test "a signed agreement says when it was signed and by whom, an unsigned one does not" do
    record_agreement(@target, Document::MOTORPOOL_POLICY_TAG, year: Current.year,
                     signed_at: Time.zone.local(2026, 4, 2, 19, 30, 0), signed_by_id: @target.id)
    record_agreement(@target, Document::MOTORPOOL_POLICY_TAG, year: @past_year,
                     signed_at: Time.zone.local(2025, 7, 9, 9, 5, 0), signed_by_id: @admin.id)
    record_agreement(@target, Document::PERSONAL_VEHICLE_AGREEMENT_TAG, year: @past_year)
    sign_in_as(@admin)

    get person_vehicles_path(@target, year: Current.year)

    assert_equal [["Personal Vehicle Agreement", "Not signed", "—", "—"],
                  ["Vehicle Use Protocol", "Signed", "Thu Apr 2, 2026 @ 19:30", "Self"]], agreement_rows

    get person_vehicles_path(@target, year: @past_year)

    assert_equal [["Personal Vehicle Agreement", "Signed", "—", "—"],
                  ["Vehicle Use Protocol", "Signed", "Wed Jul 9, 2025 @ 09:05", @admin.callsign]], agreement_rows
    assert_select "td a[href=?]", person_path(@admin), text: @admin.callsign
  end

  test "admin authorizes and deletes each type with audit logs and specific flashes" do
    sign_in_as(@admin)

    PersonAuthorization::TYPES.each do |type|
      assert_difference -> { ActionLog.where(event: "person-authorization-create", target_person_id: @target.id).count }, 1 do
        patch update_authorization_person_vehicles_path(@target, year: Current.year), params: {
          authorizations: { type => "1" }
        }
      end
      assert_redirected_to person_vehicles_path(@target, year: Current.year)
      assert_equal "Authorization added.", flash[:success]

      row = PersonAuthorization.find_by!(person_id: @target.id, year: Current.year,
                                         authorization_type: type, authorized_thru: PersonAuthorization::MANUAL)
      assert_equal @admin.id, row.authorized_by_id

      assert_difference -> { ActionLog.where(event: "person-authorization-delete", target_person_id: @target.id).count }, 1 do
        patch update_authorization_person_vehicles_path(@target, year: Current.year), params: {
          authorizations: { type => "0" }
        }
      end
      assert_redirected_to person_vehicles_path(@target, year: Current.year)
      assert_equal "Authorization deleted.", flash[:success]
      assert_not PersonAuthorization.exists?(person_id: @target.id, year: Current.year, authorization_type: type)
    end
  end

  test "repeat authorize and repeat delete clicks do not raise or write a second log row" do
    sign_in_as(@admin)

    patch update_authorization_person_vehicles_path(@target, year: Current.year), params: {
      authorizations: { PersonAuthorization::ORG_VEHICLE_INSURANCE => "1" }
    }
    assert_redirected_to person_vehicles_path(@target, year: Current.year)

    assert_no_difference -> { ActionLog.where(target_person_id: @target.id).count } do
      patch update_authorization_person_vehicles_path(@target, year: Current.year), params: {
        authorizations: { PersonAuthorization::ORG_VEHICLE_INSURANCE => "1" }
      }
    end
    assert_redirected_to person_vehicles_path(@target, year: Current.year)
    assert_equal "Authorization added.", flash[:success]

    patch update_authorization_person_vehicles_path(@target, year: Current.year), params: {
      authorizations: { PersonAuthorization::ORG_VEHICLE_INSURANCE => "0" }
    }
    assert_redirected_to person_vehicles_path(@target, year: Current.year)

    assert_no_difference -> { ActionLog.where(target_person_id: @target.id).count } do
      patch update_authorization_person_vehicles_path(@target, year: Current.year), params: {
        authorizations: { PersonAuthorization::ORG_VEHICLE_INSURANCE => "0" }
      }
    end
    assert_redirected_to person_vehicles_path(@target, year: Current.year)
    assert_equal "Authorization deleted.", flash[:success]
  end

  test "unknown type, empty payload, multiple entries, or bad value answers 400 and changes nothing" do
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, thru: PersonAuthorization::MANUAL)
    sign_in_as(@admin)

    [
      { authorizations: { "no-such-type" => "1" } },
      { authorizations: {} },
      { authorizations: { PersonAuthorization::MVR_ELIGIBLE => "1", PersonAuthorization::PERSONAL_VEHICLE => "1" } },
      { authorizations: { PersonAuthorization::MVR_ELIGIBLE => "yes" } },
      {}
    ].each do |payload|
      assert_no_difference -> { ActionLog.where(target_person_id: @target.id).count }, payload.inspect do
        patch update_authorization_person_vehicles_path(@target, year: Current.year), params: payload
      end
      assert_response :bad_request, payload.inspect
    end

    assert PersonAuthorization.exists?(person_id: @target.id, year: Current.year,
                                       authorization_type: PersonAuthorization::MVR_ELIGIBLE)
  end

  test "admin saves muted dashboard steps" do
    sign_in_as(@admin)

    patch update_muted_steps_person_vehicles_path(@target, year: Current.year), params: {
      person_event: { ignore_mvr: "1", ignore_pvr: "1" }
    }

    assert_redirected_to person_vehicles_path(@target, year: Current.year)
    assert_equal "Dashboard steps saved.", flash[:success]
    event = PersonEvent.find_for_person_year(@target.id, Current.year)
    assert event.ignore_mvr
    assert event.ignore_pvr
  end

  test "vehicle manager sees read-only authorizations without Action column or edit forms and sees View Agreements" do
    sign_in_as(@vehicle_manager)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    assert_select "th", text: "Action", count: 0
    assert_select "a", text: /Authorize|Delete Authorization/, count: 0
    assert_select "input[name='person_event[ignore_mvr]']", count: 0
    assert_select "input[name='person[vehicle_blacklisted]']", count: 0
    assert_select "a[href=?]", person_agreements_path(@target, year: Current.year), text: "View Agreements"
  end

  test "viewer without Agreements access sees read-only authorizations without edit controls or View Agreements link" do
    sign_in_as(@viewer)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    assert_select "th", text: "Action", count: 0
    assert_select "a", text: /Authorize|Delete Authorization/, count: 0
    assert_select "input[name='person_event[ignore_mvr]']", count: 0
    assert_select "input[name='person[vehicle_blacklisted]']", count: 0
    assert_select "td[data-label='Granted Through']", text: /Not authorized/
    assert_select "a[href=?]", person_agreements_path(@target, year: Current.year), count: 0
  end

  test "non-admins are refused authorization, muted-steps, and blacklist updates" do
    [@vehicle_manager, @viewer].each do |actor|
      sign_in_as(actor)

      assert_no_difference -> { PersonAuthorization.where(person_id: @target.id).count } do
        patch update_authorization_person_vehicles_path(@target, year: Current.year), params: {
          authorizations: { PersonAuthorization::ORG_VEHICLE_INSURANCE => "1" }
        }
      end
      assert_redirected_to person_vehicles_path(@target, year: Current.year)
      assert_equal "Admin permission required to update vehicle records.", flash[:error]

      assert_no_difference -> { PersonEvent.where(person_id: @target.id).count } do
        patch update_muted_steps_person_vehicles_path(@target, year: Current.year), params: {
          person_event: { ignore_mvr: "1" }
        }
      end
      assert_redirected_to person_vehicles_path(@target, year: Current.year)
      assert_equal "Admin permission required to update vehicle records.", flash[:error]

      patch update_blacklist_person_vehicles_path(@target, year: Current.year), params: {
        person: { vehicle_blacklisted: "1" }
      }
      assert_redirected_to person_vehicles_path(@target, year: Current.year)
      assert_equal "Admin permission required to update vehicle records.", flash[:error]
      assert_not @target.reload.vehicle_blacklisted
    end
  end

  test "past-year page is read-only, shows that year's rows, and notes pre-2024 history limit only before 2024" do
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, year: @past_year,
                         thru: PersonAuthorization::THRU_TEAM, entity_id: teams(:khaki_team).id)
    record_authorization(@target, PersonAuthorization::ORG_VEHICLE_INSURANCE, year: Current.year,
                         thru: PersonAuthorization::MANUAL)
    sign_in_as(@admin)

    get person_vehicles_path(@target, year: @past_year)

    assert_response :success
    assert_select "th", text: "Action", count: 0
    assert_select "a", text: /Authorize|Delete Authorization/, count: 0
    assert_select "input[name='person_event[ignore_mvr]']", count: 0
    assert_select "body", text: /Viewing a previous event year\./
    assert_no_match(/first recorded in 2024/, response.body)
    assert_equal [
      ["Motor Vehicle Record Approved", "Not authorized", "—", "—"],
      ["May Submit a Motor Vehicle Record Request", "Team: Khaki Delegation", "—", "Automatic"],
      ["May Submit a Personal Vehicle Request", "Not authorized", "—", "—"]
    ], authorization_rows

    get person_vehicles_path(@target, year: 2023)

    assert_response :success
    assert_match(/Teams, positions, and sign-ups were first recorded in 2024\./, response.body)
  end

  test "past-year authorization and muted-steps updates are rejected even for admin" do
    sign_in_as(@admin)

    assert_no_difference -> { PersonAuthorization.where(person_id: @target.id).count } do
      patch update_authorization_person_vehicles_path(@target, year: @past_year), params: {
        authorizations: { PersonAuthorization::ORG_VEHICLE_INSURANCE => "1" }
      }
    end
    assert_redirected_to person_vehicles_path(@target, year: @past_year)
    assert_equal "Vehicle authorizations may only be changed for the current year.", flash[:error]

    assert_no_difference -> { PersonEvent.where(person_id: @target.id).count } do
      patch update_muted_steps_person_vehicles_path(@target, year: @past_year), params: {
        person_event: { ignore_mvr: "1" }
      }
    end
    assert_redirected_to person_vehicles_path(@target, year: @past_year)
    assert_equal "Vehicle authorizations may only be changed for the current year.", flash[:error]
  end

  test "old flag and agreement routes are removed" do
    assert_not respond_to?(:update_mvr_flags_person_vehicles_path)
    assert_not respond_to?(:update_pvr_flags_person_vehicles_path)
    assert_not respond_to?(:update_agreements_person_vehicles_path)
    sign_in_as(@admin)

    %w[update_mvr_flags update_pvr_flags update_agreements].each do |action|
      patch "/person/#{@target.id}/vehicles/#{action}", params: { year: Current.year }
      assert_response :not_found
    end
  end

  test "year selector includes years known only from person_agreement or person_authorization and excludes year 0" do
    record_agreement(@target, Document::BEHAVIORAL_STANDARDS_AGREEMENT_TAG)
    record_agreement(@target, Document::MOTORPOOL_POLICY_TAG, year: 2023)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, year: 2022)
    sign_in_as(@admin)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    assert_select "select[name='year'] option[value='2023']", minimum: 1
    assert_select "select[name='year'] option[value='2022']", minimum: 1
    assert_select "select[name='year'] option[value='0']", count: 0
  end

  test "year selector offers a past authorization year and omits a future one" do
    past_year = Current.year - 2
    future_year = Current.year + 1
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, year: past_year)
    record_authorization(@target, PersonAuthorization::MVR_ELIGIBLE, year: future_year)
    sign_in_as(@admin)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    assert_select "select[name='year'] option[value='#{past_year}']", minimum: 1
    assert_select "select[name='year'] option[value='#{future_year}']", count: 0
  end

  test "admin updates blacklist" do
    sign_in_as(@admin)

    patch update_blacklist_person_vehicles_path(@target, year: Current.year), params: {
      person: { vehicle_blacklisted: "1" }
    }

    assert_redirected_to person_vehicles_path(@target, year: Current.year)
    assert @target.reload.vehicle_blacklisted
  end

  test "blacklisted person sees danger callout" do
    @target.update!(vehicle_blacklisted: true)
    sign_in_as(@admin)

    get person_vehicles_path(@target, year: Current.year)

    assert_response :success
    assert_select "body", text: /Vehicle Blacklisted/
  end

  private

  def authorization_rows
    table = css_select("main table").first
    table.css("tbody tr").map { |row| row.css("th, td").map { |cell| cell.text.squish } }
  end

  def agreement_rows
    table = css_select("main table")[1]
    table.css("tbody tr").map { |row| row.css("th, td").map { |cell| cell.text.squish } }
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

  def ensure_role(id, title)
    role = Role.find_or_initialize_by(id: id)
    role.title = title
    role.save!
  end

  def grant_role(person, role_id)
    PersonRole.find_or_create_by!(person_id: person.id, role_id: role_id)
    RoleManager.purge_person(person.id.to_s)
  end
end
# rubocop:enable Metrics/ClassLength
