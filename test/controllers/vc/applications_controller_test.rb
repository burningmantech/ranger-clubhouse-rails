# frozen_string_literal: true

require "test_helper"

class Vc::ApplicationsControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TimesheetAdminTestHelper
  include ReportCardTestHelper # assert_report_card
  include ActionMailer::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  setup do
    travel_to Time.zone.local(2026, 4, 16, 12, 0, 0)
    Rails.cache.clear
    Current.reset

    @vc = person(:auditor_ranger)
    @plain = person(:ranger_with_custom_gender)
    @application = prospective_application(:pending_qualified)

    ensure_role(Role::VC_INTERFACE, "Volunteer Coordinator")
    grant_role(@vc, Role::VC_INTERFACE)

    ActionMailer::Base.deliveries.clear
  end

  teardown do
    Current.reset
    travel_back
    Rails.cache.clear
    ActionMailer::Base.deliveries.clear
  end

  test "requires the VC or Admin role" do
    sign_in_as(@plain)

    get vc_applications_path
    assert_redirected_to me_root_path

    get vc_application_path(@application)
    assert_redirected_to me_root_path
  end

  test "index lists the year's applications with dashboard counts" do
    sign_in_as(@vc)

    get vc_applications_path(year: 2026)

    assert_response :success
    assert_select "body", text: /Alice Applicant/
    assert_select "body", text: /Prospective Applications/
    # The index only filters, exports and links to an application: a report.
    assert_report_card
  end

  test "index opens on the most recent intake cycle when no year is asked for" do
    sign_in_as(@vc)

    travel_to Time.zone.local(2026, 6, 30, 12, 0, 0) do
      get vc_applications_path
      assert_select "body", text: /Alice Applicant/
    end

    # After July 1 new applications are filed under next year's cycle.
    travel_to Time.zone.local(2026, 8, 10, 12, 0, 0) do
      get vc_applications_path
      assert_response :success
      assert_select "body", text: /No applications were found for 2027\./

      get vc_applications_path(year: 2026)
      assert_select "body", text: /Alice Applicant/
    end
  end

  test "index applies no filter until one is chosen" do
    sign_in_as(@vc)

    get vc_applications_path(year: 2026)

    assert_response :success
    count = ProspectiveApplication.where(year: 2026).count
    assert_select "body", text: /Showing #{count} applications/
    assert_select "a", text: /Reset Filters/, count: 0
  end

  # The fixtures' applications are 2025's and 2026's.
  test "index says so for a year with no applications" do
    sign_in_as(@vc)

    get vc_applications_path(year: 2024)

    assert_response :success
    assert_select ".empty-state", text: "No applications were found for 2024."
  end

  test "a non-hash filter param is ignored rather than raising" do
    sign_in_as(@vc)

    ["filter=x", "filter[]=a&filter[]=b", "filter"].each do |query|
      get "#{vc_applications_path(year: 2026)}&#{query}"

      assert_response :success
      assert_select "body", text: /Alice Applicant/
    end
  end

  test "index filters by status group" do
    sign_in_as(@vc)

    get vc_applications_path(year: 2026, filter: { status: "_callsign" })

    assert_response :success
    assert_select "body", text: /Casey Callsign/
    assert_select "tbody", text: /Alice Applicant/, count: 0
  end

  test "index exports the applications it shows as CSV" do
    sign_in_as(@vc)
    pat = prospective_application(:pending_unqualified)

    # All statuses, under 18 only: the one 2026 applicant who is under 18.
    get vc_applications_path(year: 2026, filter: { status: "all", age: "young" })
    export_url = assert_select("a[href*='.csv']", count: 1).first["href"]

    get export_url

    assert_response :success
    assert_match "2026-prospective-applications.csv", response.headers["Content-Disposition"]
    assert_equal [
      "Application,Status,Source,First Name,Last Name,Email,Assigned To,18 or Older,BRC Events,BRC Qualified,Last Updated",
      "A-#{pat.id},Awaiting Review,Salesforce,Pat,Pandemic,pat.pandemic@example.com,Unassigned,N,\"2020, 2021\",N,#{pat.updated_at.iso8601}"
    ], response.body.split("\n")
  end

  test "index filters through the filter bar, one chip per narrowing filter" do
    sign_in_as(@vc)

    get vc_applications_path(year: 2026, filter: { status: "_callsign" })

    assert_response :success
    assert_select "#vc-application-filters a[aria-label='Remove filter: Status: Callsign Processing']"
    assert_select "#vc-application-filters-panel select[name='filter[status]']"
    # The export rides the bar, carrying the filters it was built from.
    assert_select "#vc-application-filters a[href*='.csv'][href*='_callsign']"
    # The table links each id to its review page; no Edit control opens the read view.
    assert_select "tbody th a[href='#{vc_application_path(prospective_application(:handle_check))}']"
    assert_select "tbody a", text: "Edit", count: 0
  end

  test "edit details lists every event year as a builder checkbox in a fieldset" do
    sign_in_as(@vc)

    get edit_details_vc_application_path(@application)

    assert_response :success
    assert_select "fieldset legend", text: "Events Attended"
    assert_select "input[type=checkbox][name='prospective_application[event_years][]'][value='1986']", count: 1
    @application.all_events.each do |year|
      assert_select "input[type=checkbox][name='prospective_application[event_years][]'][value='#{year}'][checked]"
    end
  end

  test "show accepts an A- prefixed id" do
    sign_in_as(@vc)

    get vc_application_path("A-#{@application.id}")

    assert_response :success
    assert_select "body", text: /Alice Applicant/
    assert_select "body", text: /Looks solid so far/
    # Decision actions are native <details> dropdowns, one per group.
    assert_select "details.dropdown > summary", text: /Reject/
    assert_select "details.dropdown > summary", text: /Hold/
    assert_select "details.dropdown > summary", text: /Assign/
    assert_select "details.dropdown > summary", text: /Handle Actions/
  end

  test "show redirects with an error for an unknown application" do
    sign_in_as(@vc)

    get vc_application_path(999_999)

    assert_redirected_to vc_applications_path
  end

  test "show on a no-BPGUID application screens handles and related applications without false matches" do
    sign_in_as(@vc)
    holder = person(:prospective_ranger)
    assert_nil holder.bpguid

    application = ProspectiveApplication.create!(
      first_name: "Web",
      last_name: "Applicant",
      email: "web.review@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_HANDLE_CHECK,
      is_over_18: true,
      events_attended: "2023;2024",
      why_volunteer: "I want to help out.",
      why_volunteer_review: ProspectiveApplication::WHY_VOLUNTEER_REVIEW_OKAY,
      street: "10 Playa Way",
      city: "Gerlach",
      state: "NV",
      postal_code: "89412",
      country: "US",
      phone: "775 555 0190",
      handles: "OpenHandle\n#{holder.callsign}"
    )
    same_email = ProspectiveApplication.create!(email: "web.review@example.com", year: 2025)
    unrelated_web = ProspectiveApplication.create!(email: "stranger.web@example.com", year: 2026)

    get vc_application_path(application)

    assert_response :success
    assert_select "#stage-callsign li", text: /OpenHandle/ do
      assert_select "a", text: "Assign Callsign"
      assert_select ".badge", text: "Already assigned to this applicant", count: 0
    end
    assert_select "#stage-callsign li", text: /#{holder.callsign}/ do
      assert_select ".badge", text: "Taken by existing account"
      assert_select "a[href='#{person_path(holder)}']"
      assert_select ".badge", text: "Already assigned to this applicant", count: 0
    end
    assert_select "#section-related" do
      assert_select "a[href='#{vc_application_path(same_email)}']", count: 1
      assert_select "a[href='#{vc_application_path(unrelated_web)}']", count: 0
    end
  end

  test "update assigns the application and stamps the updater" do
    sign_in_as(@vc)

    patch vc_application_path(@application),
          params: { prospective_application: { assigned_person_id: @vc.id } }

    assert_redirected_to vc_application_path(@application)
    @application.reload
    assert_equal @vc.id, @application.assigned_person_id
    assert_equal @vc.id, @application.updated_by_person_id
  end

  test "update converts event year checkboxes into events_attended" do
    sign_in_as(@vc)

    patch vc_application_path(@application),
          params: { section: "details",
                    prospective_application: { event_years: ["2019", "2024"], is_over_18: "1" } }

    assert_redirected_to vc_application_path(@application)
    assert_equal [2019, 2024], @application.reload.all_events
  end

  test "details save clears every event year on the blank marker and keeps them when the field is absent" do
    sign_in_as(@vc)
    get edit_details_vc_application_path(@application)
    assert_select "input[type=hidden][name='prospective_application[event_years][]'][value='']", count: 1

    patch vc_application_path(@application),
          params: { section: "details", prospective_application: { is_over_18: "1" } }
    assert_not_empty @application.reload.all_events

    patch vc_application_path(@application),
          params: { section: "details", prospective_application: { event_years: [""], is_over_18: "1" } }
    assert_redirected_to vc_application_path(@application)
    assert_empty @application.reload.all_events
  end

  test "details save stores Experience Type and Regional Callsign, and refuses an unknown experience" do
    sign_in_as(@vc)

    patch vc_application_path(@application),
          params: { section: "details",
                    prospective_application: { experience: ProspectiveApplication::EXPERIENCE_BRC1R1,
                                               regional_callsign: "Dusty" } }
    assert_redirected_to vc_application_path(@application)
    @application.reload
    assert_equal ProspectiveApplication::EXPERIENCE_BRC1R1, @application.experience
    assert_equal "Dusty", @application.regional_callsign

    patch vc_application_path(@application),
          params: { section: "details", prospective_application: { experience: "forged" } }
    assert_response :unprocessable_entity
    assert_select "body", text: /Experience Type must be one of the listed choices\./
    assert_equal ProspectiveApplication::EXPERIENCE_BRC1R1, @application.reload.experience
  end

  test "personal info edit enforces required fields" do
    sign_in_as(@vc)

    patch vc_application_path(@application),
          params: { section: "personal_info",
                    prospective_application: { first_name: "Alice", last_name: "Applicant",
                                               email: "alice.applicant@example.com",
                                               street: "", city: "Example City", state: "NV",
                                               postal_code: "99999", country: "US",
                                               phone: "775 555 0100" } }

    assert_response :unprocessable_entity
    assert_equal "1 Example St", @application.reload.street
  end

  test "status endpoint records rejections and emails for more-handles" do
    sign_in_as(@vc)

    assert_difference ["MailLog.count", "ActionMailer::Base.deliveries.size"], 1 do
      post status_vc_application_path(@application),
           params: { status: ProspectiveApplication::STATUS_MORE_HANDLES, message: "None were usable" }
    end

    assert_redirected_to vc_application_path(@application)
    @application.reload
    assert_equal ProspectiveApplication::STATUS_MORE_HANDLES, @application.status
    assert_equal "", @application.handles
    assert_equal ["Dusty Dawn", "Sparkle Pony"], @application.rejected_handles.first["handles"]
  end

  test "status endpoint sets the approved handle when approving" do
    sign_in_as(@vc)
    application = prospective_application(:handle_check)

    assert_difference "ActionMailer::Base.deliveries.size", 1 do
      post status_vc_application_path(application),
           params: { status: ProspectiveApplication::STATUS_APPROVED, approved_handle: "Moonbeam" }
    end

    application.reload
    assert_equal ProspectiveApplication::STATUS_APPROVED, application.status
    assert_equal "Moonbeam", application.approved_handle
    assert_includes ActionMailer::Base.deliveries.last.subject, "your Ranger Radio Handle has been approved!"
  end

  test "after a PII fix returns an application to pending with an approved callsign, Approve Application shows and emails the callsign" do
    sign_in_as(@vc)
    application = prospective_application(:handle_check)
    application.update!(
      status: ProspectiveApplication::STATUS_PENDING,
      approved_handle: "Moonbeam"
    )

    get vc_application_path(application)

    assert_response :success
    assert_select "#stage-personal_info[open]"
    assert_select "#stage-personal_info form[action='#{status_vc_application_path(application)}']" do
      assert_select "input[name='status'][value='#{ProspectiveApplication::STATUS_APPROVED}']"
      assert_select "input[type=submit][value='Approve Application']"
    end
    assert_select "#stage-decision a", text: "Approve Application"
    assert_select "#stage-decision a", text: "Approve for Callsign Processing", count: 0

    assert_difference ["MailLog.count", "ActionMailer::Base.deliveries.size"], 1 do
      post status_vc_application_path(application),
           params: { status: ProspectiveApplication::STATUS_APPROVED }
    end

    assert_redirected_to vc_application_path(application)
    application.reload
    assert_equal ProspectiveApplication::STATUS_APPROVED, application.status
    assert_equal "Moonbeam", application.approved_handle
    mail = ActionMailer::Base.deliveries.last
    assert_includes mail.subject, "your Ranger Radio Handle has been approved!"
    assert_includes((mail.html_part || mail).body.to_s, "Moonbeam")

    # Still shows when status is pii-issue with nothing missing and callsign approved.
    application.update!(status: ProspectiveApplication::STATUS_HOLD_PII_ISSUE)
    get vc_application_path(application)
    assert_response :success
    assert_select "#stage-personal_info input[type=submit][value='Approve Application']", count: 1

    # Hidden when no callsign is approved or PII is still missing.
    application.update!(approved_handle: "")
    get vc_application_path(application)
    assert_response :success
    assert_select "input[type=submit][value='Approve Application']", count: 0

    application.update!(approved_handle: "Moonbeam", phone: "")
    get vc_application_path(application)
    assert_response :success
    assert_select "input[type=submit][value='Approve Application']", count: 0
  end

  test "adjust status via update sends no email" do
    sign_in_as(@vc)

    assert_no_difference "ActionMailer::Base.deliveries.size" do
      patch vc_application_path(@application),
            params: { prospective_application: { status: ProspectiveApplication::STATUS_DUPLICATE } }
    end

    assert_equal ProspectiveApplication::STATUS_DUPLICATE, @application.reload.status
  end

  test "problem_review flags the paragraph and records a comment" do
    sign_in_as(@vc)

    assert_difference -> { @application.notes.count }, 1 do
      post problem_review_vc_application_path(@application), params: { message: "Single sentence only" }
    end

    @application.reload
    assert_equal ProspectiveApplication::WHY_VOLUNTEER_REVIEW_PROBLEM, @application.why_volunteer_review
    note = @application.notes.order(:created_at).last
    assert_equal ProspectiveApplicationNote::TYPE_VC_COMMENT, note.type
    assert_equal "Why Ranger Review: Single sentence only", note.note
  end

  test "preview_email renders the status email" do
    sign_in_as(@vc)

    get preview_email_vc_application_path(@application, status: ProspectiveApplication::STATUS_HOLD_AGE_ISSUE)

    assert_response :success
    assert_includes response.body, "under 18 years old"
    assert_equal "sandbox", response.headers["Content-Security-Policy"]
  end

  test "send_email delivers a raw email and logs it" do
    sign_in_as(@vc)

    assert_difference ["MailLog.count", "ActionMailer::Base.deliveries.size"], 1 do
      post send_email_vc_application_path(@application),
           params: { subject: "Hey Alice, question", message: "Just checking in." }
    end

    mail = ActionMailer::Base.deliveries.last
    assert_equal "Hey Alice, question", mail.subject
    assert_equal ["alice.applicant@example.com"], mail.to
  end

  # The subject field has no limit and the mail log's column holds 255
  # characters. The email goes once with all of it, the audit entry keeps all
  # of it, and the mail log row keeps it cut.
  test "send_email with a subject longer than the mail log's column sends it once and logs it cut" do
    sign_in_as(@vc)
    subject = "x" * 300

    assert_difference ["MailLog.count", "ActionMailer::Base.deliveries.size"], 1 do
      post send_email_vc_application_path(@application), params: { subject:, message: "Just checking in." }
    end

    assert_equal subject, ActionMailer::Base.deliveries.last.subject
    assert_equal "#{"x" * 252}...", MailLog.where(prospective_application_id: @application.id).sole.subject
    emailed = ProspectiveApplicationLog.where(prospective_application_id: @application.id,
                                              action: ProspectiveApplicationLog::ACTION_EMAILED).sole
    assert_equal subject, emailed.data["subject"]
    assert_redirected_to vc_application_path(@application)
    assert_equal "Email sent.", flash[:success]
  end

  test "notes can be created, updated, and deleted" do
    sign_in_as(@vc)

    assert_difference -> { @application.notes.count }, 1 do
      post vc_application_notes_path(@application),
           params: { note: "New comment", type: ProspectiveApplicationNote::TYPE_VC_COMMENT }
    end

    note = @application.notes.order(:created_at).last
    patch vc_application_note_path(@application, note), params: { note: "Edited comment" }
    assert_equal "Edited comment", note.reload.note

    assert_difference -> { @application.notes.count }, -1 do
      delete vc_application_note_path(@application, note)
    end
  end

  # SEC-AUTHZ-1-11: any VC may change any note, so the audit log says who did.
  test "another VC's edit and delete of a note are in the application's audit log" do
    note = @application.notes.create!(person: @vc, note: "First words", type: ProspectiveApplicationNote::TYPE_VC_COMMENT)
    grant_role(@plain, Role::VC_INTERFACE)
    sign_in_as(@plain)

    patch vc_application_note_path(@application, note), params: { note: "Other words" }
    edited = @application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_NOTE_UPDATED).sole
    assert_equal @plain.id, edited.person_id
    assert_equal({ "written_by" => @vc.callsign, "note" => ["First words", "Other words"] }, edited.data)

    # Saving the same words is no edit.
    assert_no_difference -> { @application.audit_logs.count } do
      patch vc_application_note_path(@application, note), params: { note: "Other words" }
    end

    delete vc_application_note_path(@application, note)
    deleted = @application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_NOTE_DELETED).sole
    assert_equal @plain.id, deleted.person_id
    assert_equal({ "written_by" => @vc.callsign, "note" => ["Other words", nil] }, deleted.data)

    get vc_application_path(@application)
    assert_select "strong", text: "Note edited"
    assert_select "strong", text: "Note deleted"
    assert_select "s", text: "Other words"
  end

  test "a note too long for one audit entry is still edited, and logged cut short" do
    long = "x" * 40_000
    note = @application.notes.create!(note: long, type: ProspectiveApplicationNote::TYPE_VC)
    sign_in_as(@vc)

    patch vc_application_note_path(@application, note), params: { note: "#{long}y" }

    assert_equal "#{long}y", note.reload.note
    logged = @application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_NOTE_UPDATED).sole.data
    assert_nil logged["written_by"]
    assert_equal [ProspectiveApplicationNote::LOGGED_NOTE_BYTES] * 2, logged["note"].map(&:bytesize)
  end

  test "destroy removes the application and its dependents" do
    sign_in_as(@vc)
    id = @application.id

    delete vc_application_path(@application)

    assert_redirected_to vc_applications_path(year: 2026)
    assert_not ProspectiveApplication.exists?(id)
    assert_equal 0, ProspectiveApplicationNote.where(prospective_application_id: id).count
    assert_equal 0, ProspectiveApplicationLog.where(prospective_application_id: id).count
  end

  test "search requires at least 3 characters" do
    sign_in_as(@vc)

    get search_vc_applications_path(query: "ab")

    assert_redirected_to vc_applications_path
  end

  test "search finds applications across years" do
    sign_in_as(@vc)

    get search_vc_applications_path(query: "alice.applicant@example.com")

    assert_response :success
    assert_select "body", text: /Alice Applicant/
    assert_select "input[name=query][placeholder='A-nnnn, R-nnnn, name, email, BPGUID, or UUID']"
  end

  test "search finds applications by UUID and by BPGUID" do
    sign_in_as(@vc)
    by_uuid = ProspectiveApplication.create!(
      first_name: "Ursa", last_name: "Uuid", email: "ursa.uuid@example.com", year: 2026
    )
    bpguid = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
    ProspectiveApplication.create!(
      first_name: "Bea", last_name: "Bpguid", email: "bea.bpguid@example.com", year: 2025, bpguid:
    )

    get vc_applications_path(year: 2026)
    assert_response :success
    assert_select "input[name=query][placeholder='A-nnnn, R-nnnn, name, email, BPGUID, or UUID']"

    get search_vc_applications_path(query: by_uuid.uuid)
    assert_response :success
    assert_select "tbody", text: /Ursa Uuid/
    assert_select "tbody", text: /Bea Bpguid/, count: 0

    get search_vc_applications_path(query: bpguid)
    assert_response :success
    assert_select "tbody", text: /Bea Bpguid/
    assert_select "tbody", text: /Ursa Uuid/, count: 0
  end

  test "a row with a NULL uuid does not break the VC list or review page" do
    sign_in_as(@vc)
    application = ProspectiveApplication.create!(
      first_name: "Null", last_name: "UuidRow", email: "null.uuid@example.com", year: 2026
    )
    application.update_column(:uuid, nil)
    assert_nil application.reload.uuid

    get vc_applications_path(year: 2026)
    assert_response :success
    assert_select "tbody", text: /Null UuidRow/

    get vc_application_path(application)
    assert_response :success
    assert_select "body", text: /Null UuidRow/

    patch vc_application_path(application),
          params: { prospective_application: { assigned_person_id: @vc.id } }
    assert_redirected_to vc_application_path(application)
    assert_equal @vc.id, application.reload.assigned_person_id
    assert_nil application.uuid
  end

  test "extract_handles renders the review dialog with flagged handles" do
    sign_in_as(@vc)

    with_stubbed_extraction([["Dusty Dawn", []], ["Merde", ["French profanity."]]]) do
      post extract_handles_vc_application_path(@application)
    end

    assert_response :success
    assert_select "turbo-frame#modal"
    assert_includes response.body, "Dusty Dawn"
    assert_includes response.body, "French profanity."
  end

  test "a non-hash prospective_application param is refused rather than raising" do
    sign_in_as(@vc)

    patch vc_application_path(@application), params: { prospective_application: "x" }

    assert_response :bad_request
  end

  test "update persists problem handles submitted as JSON" do
    sign_in_as(@vc)

    patch vc_application_path(@application),
          params: { prospective_application: {
            handles: "Dusty Dawn\nMerde",
            problem_handles: [["Merde", ["French profanity."]]].to_json
          } }

    assert_redirected_to vc_application_path(@application)
    assert_equal [["Merde", ["French profanity."]]], @application.reload.problem_handles
  end

  test "problem handles that are not a JSON list are ignored rather than raising" do
    flagged = [["Merde", ["French profanity."]]]
    sign_in_as(@vc)
    patch vc_application_path(@application),
          params: { prospective_application: { handles: "Merde", problem_handles: flagged.to_json } }

    # A list or hash in place of the JSON string, then JSON that is not a list.
    [["x"], { a: "b" }, "5", "\"text\""].each do |value|
      patch vc_application_path(@application),
            params: { prospective_application: { handles: "Merde", problem_handles: value } }

      assert_redirected_to vc_application_path(@application), value.inspect
    end
    assert_equal flagged, @application.reload.problem_handles

    get vc_application_path(@application)
    assert_response :success
  end

  test "dialogs render into the modal frame" do
    sign_in_as(@vc)

    get dialog_vc_application_path(@application, dialog: "send_email")

    assert_response :success
    assert_select "turbo-frame#modal"
    assert_select "dialog"
  end

  test "index displays the labels for email-verify, complete-application, and queued statuses" do
    sign_in_as(@vc)

    ProspectiveApplication.create!(
      email: "verify.status@example.com", year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY
    )
    ProspectiveApplication.create!(
      email: "complete.status@example.com", year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION
    )
    ProspectiveApplication.create!(
      email: "queued.status@example.com", year: 2026,
      status: ProspectiveApplication::STATUS_QUEUED
    )

    get vc_applications_path(year: 2026, filter: { status: "all" })

    assert_response :success
    assert_select "tbody .badge-secondary", text: "Email Verification"
    assert_select "tbody .badge-secondary", text: "Completing Application"
    assert_select "tbody .badge-secondary", text: "Queued"

    # Incomplete statuses stay out of the On Hold group.
    get vc_applications_path(year: 2026, filter: { status: Vc::ApplicationFilterForm::GROUP_HELD })
    assert_response :success
    assert_select "tbody", text: /verify\.status@example\.com/, count: 0
    assert_select "tbody", text: /complete\.status@example\.com/, count: 0
  end

  test "show renders the withheld notice instead of an iframe for withheld mail log rows" do
    sign_in_as(@vc)
    application = ProspectiveApplication.create!(
      email: "withheld.log@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION
    )

    ProspectiveApplication::EmailVerificationMailer.notify(application:).deliver_now
    ProspectiveApplication::ApplicationLinkMailer.notify(application:).deliver_now

    get vc_application_path(application)

    assert_response :success
    assert_select ".empty-state", text: "The text of this email isn't kept, so it can't be shown.", count: 1
    assert_select "iframe", count: 1
  end

  test "index counts email-verify and complete-application under Incomplete and nowhere else" do
    sign_in_as(@vc)

    # Record baseline dashboard counts before adding incomplete rows.
    get vc_applications_path(year: 2026)
    assert_response :success
    baseline = dashboard_counts_from_response

    verify_app = ProspectiveApplication.create!(
      email: "bucket.verify@example.com", year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY
    )
    complete_app = ProspectiveApplication.create!(
      email: "bucket.complete@example.com", year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION
    )

    get vc_applications_path(year: 2026)
    assert_response :success
    after = dashboard_counts_from_response

    assert_equal baseline.merge("Incomplete" => baseline["Incomplete"] + 2), after

    # Filtering by Incomplete shows both and excludes pending/handle-check.
    get vc_applications_path(year: 2026, filter: { status: Vc::ApplicationFilterForm::GROUP_INCOMPLETE })
    assert_response :success
    assert_select "tbody", text: /#{verify_app.application_id}/
    assert_select "tbody", text: /#{complete_app.application_id}/
    assert_select "tbody", text: /Alice Applicant/, count: 0
  end

  test "incomplete applications render with blank answers, show their banner, and hide decision and email controls" do
    sign_in_as(@vc)
    sent_at = Time.zone.local(2026, 4, 15, 9, 30, 0)

    [
      [ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY, /waiting on email verification/i, false],
      [ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION, /waiting on the applicant to finish the form/i, true]
    ].each do |status, banner_pattern, shows_link|
      application = ProspectiveApplication.create!(
        email: "#{status}@example.com",
        year: 2026,
        status:,
        email_verification_sent_at: sent_at
      )

      get vc_application_path(application)

      assert_response :success
      assert_select "h1", text: /Application #{application.application_id} — #{Regexp.escape(application.email)}/
      assert_select ".box-info", text: banner_pattern
      assert_select ".box-info", text: /Wed Apr 15, 2026 @ 09:30/
      assert_select "body", text: /Web Form/
      assert_select "body", text: /Updated Thu Apr 16 @ 12:00/

      # No approve, assign-callsign, hold, reject, or send-email controls.
      assert_select "a", text: "Email", count: 0
      assert_select "a", text: "Approve for Callsign Processing", count: 0
      assert_select "a", text: "Assign Callsign", count: 0
      assert_select "a", text: "Ask for Event Confirmation", count: 0
      assert_select "a", text: "Ask for Age Confirmation", count: 0
      assert_select "a", text: /Raise Issue with Applicant/, count: 0
      assert_select "details.dropdown > summary", text: /Reject/, count: 0
      assert_select "details.dropdown > summary", text: /Hold/, count: 0
      assert_select "details.dropdown > summary", text: /Handle Actions/, count: 0

      # Adjust Status stays available as the emergency path.
      assert_select "a[href='#{dialog_vc_application_path(application, dialog: "adjust_status")}']",
                    text: "Adjust Status"

      # Applicant link appears behind the copy control only once email is verified.
      if shows_link
        assert_select "button[data-controller='copy-to-clipboard'][data-copy-to-clipboard-content-value='#{volunteer_application_url(id: application.uuid)}']",
                      count: 1
      else
        assert_select "button[data-controller='copy-to-clipboard']", count: 0
        assert_not_includes response.body, application.uuid
      end
    end
  end

  test "server refuses workflow status, email, problem_review, and blocked dialogs on incomplete applications" do
    sign_in_as(@vc)
    application = ProspectiveApplication.create!(
      email: "guarded.incomplete@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY
    )

    assert_no_difference ["ActionMailer::Base.deliveries.size", "MailLog.count"] do
      post status_vc_application_path(application), params: { status: ProspectiveApplication::STATUS_APPROVED }
      assert_redirected_to vc_application_path(application)
      assert_match(/incomplete/i, flash[:error])
      assert_equal ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY, application.reload.status

      post send_email_vc_application_path(application), params: { subject: "Hi", message: "Test" }
      assert_redirected_to vc_application_path(application)

      post problem_review_vc_application_path(application), params: { message: "Short" }
      assert_redirected_to vc_application_path(application)
      assert_equal ProspectiveApplication::WHY_VOLUNTEER_REVIEW_UNREVIEWED, application.reload.why_volunteer_review

      get preview_email_vc_application_path(application, status: ProspectiveApplication::STATUS_APPROVED)
      assert_redirected_to vc_application_path(application)

      %w[send_email status_message approve_callsign more_handles problem_review edit_approved_handle].each do |dialog|
        get dialog_vc_application_path(application, dialog:)
        assert_redirected_to vc_application_path(application), "expected dialog #{dialog} to be refused"
      end
    end

    # Adjust Status dialog and PATCH update stay allowed as the emergency path.
    get dialog_vc_application_path(application, dialog: "adjust_status")
    assert_response :success
    assert_select "#adjust-status-dialog"

    patch vc_application_path(application),
          params: { prospective_application: { status: ProspectiveApplication::STATUS_DUPLICATE } }
    assert_redirected_to vc_application_path(application)
    assert_equal ProspectiveApplication::STATUS_DUPLICATE, application.reload.status
  end

  test "title, edit pages, and Send Email dialog show the email when there is no name" do
    sign_in_as(@vc)
    application = ProspectiveApplication.create!(
      email: "nameless.applicant@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_PENDING
    )

    get vc_application_path(application)
    assert_response :success
    assert_select "h1", text: /Application #{application.application_id} — nameless\.applicant@example\.com/

    get edit_details_vc_application_path(application)
    assert_response :success
    assert_select "body", text: /nameless\.applicant@example\.com/

    get edit_personal_info_vc_application_path(application)
    assert_response :success
    assert_select "body", text: /nameless\.applicant@example\.com/

    get dialog_vc_application_path(application, dialog: "send_email")
    assert_response :success
    assert_select "#send-email-dialog", text: /Email nameless\.applicant@example\.com/
  end

  test "CSV includes Source and falls back Last Updated to updated_at after an applicant edit" do
    sign_in_as(@vc)
    web_app = ProspectiveApplication.create!(
      email: "web.csv@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION,
      is_over_18: true,
      events_attended: "2024"
    )
    assert_nil web_app.updated_by_person_at

    get vc_applications_path(year: 2026, format: :csv, filter: { status: Vc::ApplicationFilterForm::GROUP_INCOMPLETE })

    assert_response :success
    lines = response.body.split("\n")
    assert_equal "Application,Status,Source,First Name,Last Name,Email,Assigned To,18 or Older,BRC Events,BRC Qualified,Last Updated",
                 lines.first
    assert_equal "A-#{web_app.id},Completing Application,Web Form,,,web.csv@example.com,Unassigned,Y,2024,Y,#{web_app.updated_at.iso8601}",
                 lines.second
  end

  test "show names the questionnaire version a web application was made with" do
    sign_in_as(@vc)
    version = prospective_questionnaire(:active_default)
    application = ProspectiveApplication.create!(
      email: "version@example.com", year: 2026, prospective_questionnaire: version,
      status: ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION
    )

    get vc_application_path(application)

    assert_select "a[href=?]", edit_vc_prospective_questionnaire_path(version), text: version.title
  end

  test "multiple active applications warning ignores email-verify and rejected siblings" do
    sign_in_as(@vc)
    ProspectiveApplication.create!(
      email: @application.email,
      year: @application.year,
      status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY
    )
    ProspectiveApplication.create!(
      email: @application.email,
      year: @application.year,
      status: ProspectiveApplication::STATUS_REJECT_UNQUALIFIED
    )

    get vc_application_path(@application)

    assert_response :success
    assert_select "body", text: /Multiple active applications found for this year/, count: 0

    # Adding another active application in the same year raises the warning.
    ProspectiveApplication.create!(
      email: @application.email,
      year: @application.year,
      status: ProspectiveApplication::STATUS_PENDING
    )

    get vc_application_path(@application)

    assert_response :success
    assert_select ".box-warning", text: /Multiple active applications found for this year/
  end

  test "show omits the applicant link copy control when a verified application has no UUID" do
    sign_in_as(@vc)
    application = ProspectiveApplication.create!(
      email: "nouuid.complete@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION
    )
    application.update_column(:uuid, nil)

    get vc_application_path(application)

    assert_response :success
    assert_select "button[data-controller='copy-to-clipboard']", count: 0
  end

  test "in August 2026 index admits year 2027 and offers it in the year selector" do
    travel_to Time.zone.local(2026, 8, 15, 12, 0, 0)
    Current.reset
    sign_in_as(@vc)

    next_year_app = ProspectiveApplication.create!(
      first_name: "Nora", last_name: "Nextyear", email: "nora.nextyear@example.com",
      year: 2027, status: ProspectiveApplication::STATUS_QUEUED
    )

    get vc_applications_path(year: 2027, filter: { status: "all" })

    assert_response :success
    assert_select "select#year-selector-compact option[value='2027'][selected]"
    assert_select "tbody", text: /Nora Nextyear/
    assert_select "tbody", text: /Alice Applicant/, count: 0
    assert_select ".box-warning", text: /You are viewing a prior year/, count: 0

    # A year past next year falls back to the most recent intake cycle (2027).
    get vc_applications_path(year: 2028, filter: { status: "all" })
    assert_response :success
    assert_select "select#year-selector-compact option[value='2027'][selected]"
    assert_select "tbody", text: /Nora Nextyear/

    # Prior year (2025) still shows the prior-year banner on index.
    get vc_applications_path(year: 2025)
    assert_response :success
    assert_select ".box-warning", text: /You are viewing a prior year/
  end

  test "before July 2 index clamps next year back to current year and omits it from the selector" do
    travel_to Time.zone.local(2026, 7, 1, 12, 0, 0)
    Current.reset
    sign_in_as(@vc)

    get vc_applications_path(year: 2027)

    assert_response :success
    assert_select "select#year-selector-compact option[value='2027']", count: 0
    assert_select "select#year-selector-compact option[value='2026'][selected]"
  end

  test "show displays no prior-year banner for a 2027 application in 2026 and shows one for 2025" do
    travel_to Time.zone.local(2026, 8, 15, 12, 0, 0)
    Current.reset
    sign_in_as(@vc)

    next_year_app = ProspectiveApplication.create!(
      first_name: "Nora", last_name: "Nextyear", email: "nora.banner@example.com",
      year: 2027, status: ProspectiveApplication::STATUS_QUEUED
    )
    prior_year_app = prospective_application(:created_account) # year 2025

    get vc_application_path(next_year_app)
    assert_response :success
    assert_select ".box-warning", text: /prior year/, count: 0

    get vc_application_path(prior_year_app)
    assert_response :success
    assert_select ".box-warning", text: /You are viewing an application from a prior year/
  end

  test "index counts queued rows under Queued and nowhere else and filters them" do
    sign_in_as(@vc)

    get vc_applications_path(year: 2026)
    assert_response :success
    baseline = dashboard_counts_from_response

    queued_one = ProspectiveApplication.create!(
      first_name: "Quinn", last_name: "Queued", email: "quinn.queued@example.com",
      year: 2026, status: ProspectiveApplication::STATUS_QUEUED
    )
    queued_two = ProspectiveApplication.create!(
      first_name: "Quincy", last_name: "Queued", email: "quincy.queued@example.com",
      year: 2026, status: ProspectiveApplication::STATUS_QUEUED
    )

    get vc_applications_path(year: 2026)
    assert_response :success
    after = dashboard_counts_from_response

    assert_equal baseline.merge("Queued" => baseline["Queued"] + 2), after

    get vc_applications_path(year: 2026, filter: { status: ProspectiveApplication::STATUS_QUEUED })
    assert_response :success
    assert_select "tbody", text: /#{queued_one.application_id}/
    assert_select "tbody", text: /#{queued_two.application_id}/
    assert_select "tbody", text: /Alice Applicant/, count: 0
  end

  test "release button shows only on the open cycle's year with queued rows between March 1 and July 1" do
    queued_2027 = ProspectiveApplication.create!(
      first_name: "Quinn", last_name: "Future", email: "quinn.2027@example.com",
      year: 2027, status: ProspectiveApplication::STATUS_QUEUED
    )
    ProspectiveApplication.create!(
      first_name: "Old", last_name: "Queue", email: "old.2026@example.com",
      year: 2026, status: ProspectiveApplication::STATUS_QUEUED
    )

    # Before March 1, 2027: hidden on 2027.
    travel_to Time.zone.local(2027, 2, 28, 12, 0, 0)
    Current.reset
    sign_in_as(@vc)
    get vc_applications_path(year: 2027)
    assert_response :success
    assert_select "a", text: "Release Queued Applications", count: 0

    # March 1, 2027 (open): shown on 2027 with confirm dialog naming the count; hidden on 2026.
    travel_to Time.zone.local(2027, 3, 1, 12, 0, 0)
    Current.reset
    get vc_applications_path(year: 2027)
    assert_response :success
    button = assert_select("a[data-turbo-method='post'][href='#{release_queued_vc_applications_path(year: 2027)}']",
                           text: "Release Queued Applications", count: 1).first
    assert_includes button["data-turbo-confirm"], "Release 1 queued application to Pending?"

    get vc_applications_path(year: 2026)
    assert_response :success
    assert_select "a", text: "Release Queued Applications", count: 0

    # July 1, 2027 (last open day): still shown on 2027.
    travel_to Time.zone.local(2027, 7, 1, 12, 0, 0)
    Current.reset
    get vc_applications_path(year: 2027)
    assert_response :success
    assert_select "a", text: "Release Queued Applications", count: 1

    # July 2, 2027 (closed): hidden on 2027.
    travel_to Time.zone.local(2027, 7, 2, 12, 0, 0)
    Current.reset
    get vc_applications_path(year: 2027)
    assert_response :success
    assert_select "a", text: "Release Queued Applications", count: 0

    # Back in open window, once no queued rows remain: hidden on 2027.
    travel_to Time.zone.local(2027, 3, 15, 12, 0, 0)
    Current.reset
    queued_2027.update!(status: ProspectiveApplication::STATUS_PENDING)
    get vc_applications_path(year: 2027)
    assert_response :success
    assert_select "a", text: "Release Queued Applications", count: 0
  end

  test "release_queued moves every queued row of the open cycle year to pending, writes one log each, and emails each applicant" do
    travel_to Time.zone.local(2027, 3, 1, 12, 0, 0)
    Current.reset
    sign_in_as(@vc)

    queued_one = ProspectiveApplication.create!(
      first_name: "Quinn", last_name: "One", email: "quinn.one@example.com",
      year: 2027, status: ProspectiveApplication::STATUS_QUEUED
    )
    queued_two = ProspectiveApplication.create!(
      first_name: "Quinn", last_name: "Two", email: "quinn.two@example.com",
      year: 2027, status: ProspectiveApplication::STATUS_QUEUED
    )
    incomplete_2027 = ProspectiveApplication.create!(
      email: "still.verifying@example.com",
      year: 2027, status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY
    )
    queued_2026 = ProspectiveApplication.create!(
      first_name: "Last", last_name: "Year", email: "last.year@example.com",
      year: 2026, status: ProspectiveApplication::STATUS_QUEUED
    )

    perform_enqueued_jobs { post release_queued_vc_applications_path(year: 2027) }

    assert_redirected_to vc_applications_path(year: 2027)
    assert_equal "2 applications released to Pending.", flash[:success]
    assert_equal [["quinn.one@example.com"], ["quinn.two@example.com"]],
                 ActionMailer::Base.deliveries.map(&:to).sort
    assert_equal [[queued_one.id, @vc.id], [queued_two.id, @vc.id]],
                 MailLog.where(prospective_application_id: [queued_one, queued_two])
                        .order(:prospective_application_id).pluck(:prospective_application_id, :sender_id)

    [queued_one, queued_two].each do |application|
      application.reload
      assert_equal ProspectiveApplication::STATUS_PENDING, application.status
      assert_equal @vc.id, application.updated_by_person_id

      log = application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_UPDATED).sole
      assert_equal @vc.id, log.person_id
      assert_equal [ProspectiveApplication::STATUS_QUEUED, ProspectiveApplication::STATUS_PENDING], log.data["status"]
    end

    assert_equal ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY, incomplete_2027.reload.status
    assert_equal ProspectiveApplication::STATUS_QUEUED, queued_2026.reload.status
  end

  test "release_queued refuses requests outside the open cycle or for another year" do
    queued_2027 = ProspectiveApplication.create!(
      email: "guarded.2027@example.com", year: 2027, status: ProspectiveApplication::STATUS_QUEUED
    )
    queued_2026 = ProspectiveApplication.create!(
      email: "guarded.2026@example.com", year: 2026, status: ProspectiveApplication::STATUS_QUEUED
    )

    # Before March 1, 2027.
    travel_to Time.zone.local(2027, 2, 28, 12, 0, 0)
    Current.reset
    sign_in_as(@vc)
    post release_queued_vc_applications_path(year: 2027)
    assert_redirected_to vc_applications_path(year: 2027)
    assert_match(/intake cycle is open/i, flash[:error])
    assert_equal ProspectiveApplication::STATUS_QUEUED, queued_2027.reload.status

    # During open 2027 cycle: wrong year (2026), out-of-range year (2028), and missing year are all refused.
    travel_to Time.zone.local(2027, 4, 1, 12, 0, 0)
    Current.reset
    post release_queued_vc_applications_path(year: 2026)
    assert_redirected_to vc_applications_path(year: 2026)
    assert_match(/2027 intake cycle/, flash[:error])
    assert_equal ProspectiveApplication::STATUS_QUEUED, queued_2026.reload.status

    post release_queued_vc_applications_path(year: 2028)
    assert_redirected_to vc_applications_path(year: 2027)
    assert_match(/2027 intake cycle/, flash[:error])
    assert_equal ProspectiveApplication::STATUS_QUEUED, queued_2027.reload.status

    post release_queued_vc_applications_path
    assert_redirected_to vc_applications_path(year: 2027)
    assert_match(/2027 intake cycle/, flash[:error])
    assert_equal ProspectiveApplication::STATUS_QUEUED, queued_2027.reload.status

    # After July 1, 2027.
    travel_to Time.zone.local(2027, 7, 2, 12, 0, 0)
    Current.reset
    post release_queued_vc_applications_path(year: 2027)
    assert_redirected_to vc_applications_path(year: 2027)
    assert_match(/intake cycle is open/i, flash[:error])
    assert_equal ProspectiveApplication::STATUS_QUEUED, queued_2027.reload.status
  end

  test "release_queued reports a row that fails to save instead of swallowing the failure" do
    travel_to Time.zone.local(2027, 3, 15, 12, 0, 0)
    Current.reset
    sign_in_as(@vc)

    valid_row = ProspectiveApplication.create!(
      email: "valid.release@example.com", year: 2027, status: ProspectiveApplication::STATUS_QUEUED
    )
    invalid_row = ProspectiveApplication.create!(
      email: "broken.sf@example.com", year: 2027, status: ProspectiveApplication::STATUS_QUEUED,
      salesforce_id: "a01SFBROKEN", bpguid: "TEMP-BPGUID"
    )
    invalid_row.update_column(:bpguid, nil)

    assert_enqueued_emails(1) { post release_queued_vc_applications_path(year: 2027) }

    assert_redirected_to vc_applications_path(year: 2027)
    assert_equal ProspectiveApplication::STATUS_PENDING, valid_row.reload.status
    assert_equal ProspectiveApplication::STATUS_QUEUED, invalid_row.reload.status
    assert_match(/1 application released to Pending\./, flash[:error])
    assert_match(/#{invalid_row.application_id}/, flash[:error])
  end

  private

  def dashboard_counts_from_response
    css_select("a[aria-label^='Filter by ']").each_with_object({}) do |link, counts|
      match = link["aria-label"].match(/\AFilter by (.+), (\d+) applications\z/)
      counts[match[1]] = match[2].to_i if match
    end
  end

  # Replace the Gemini call with a canned result for the duration of the block.
  def with_stubbed_extraction(result)
    original = AiHandlesExtract.method(:execute)
    AiHandlesExtract.define_singleton_method(:execute) { |_text| result }
    yield
  ensure
    AiHandlesExtract.define_singleton_method(:execute, original)
  end

  test "show prints the audit log as a timeline in the reader's words" do
    sign_in_as(@vc)
    ProspectiveApplicationLog.create!(
      prospective_application: @application, action: ProspectiveApplicationLog::ACTION_UPDATED, person: @vc,
      data: {
        "status" => [ProspectiveApplication::STATUS_QUEUED, ProspectiveApplication::STATUS_MORE_HANDLES],
        "handles" => ["Alpha\nBravo", ""],
        "review_person_id" => [nil, @vc.id],
        "rejected_handles" => [nil, [{ "handles" => %w[Alpha Bravo], "message" => "Alpha\nBravo\n\nTry again.",
                                       "rejected_by_id" => @vc.id }]]
      }
    )
    ProspectiveApplicationLog.create!(
      prospective_application: @application, action: ProspectiveApplicationLog::ACTION_UPDATED,
      data: { "first_name" => ["", "Pat"] }
    )

    get vc_application_path(@application)

    assert_response :success
    more_handles = ProspectiveApplication::STATUS_LABELS[ProspectiveApplication::STATUS_MORE_HANDLES]
    assert_select "li strong", text: "Status changed to #{more_handles}"
    assert_select "li strong", text: "First Name added"
    assert_select "li", text: /First Name added\s+by Applicant/
    assert_select "dt", text: "Reviewed By"
    assert_select "dd", text: @vc.callsign
    assert_select "dd", text: /\u201CTry again.\u201D\s*Rejected by #{@vc.callsign}/
    assert_select "dd s", text: /Alpha\s*Bravo/
    assert_no_match(/rejected_by_id|review_person_id/, response.body)
  end
end
