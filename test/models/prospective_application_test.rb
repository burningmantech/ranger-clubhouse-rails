# frozen_string_literal: true

require "test_helper"

class ProspectiveApplicationTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers

  setup do
    travel_to Time.zone.local(2026, 4, 16, 12, 0, 0)
    Current.reset
    @application = prospective_application(:pending_qualified)
  end

  teardown do
    Current.reset
    travel_back
  end

  test "qualifying_years returns the ten calendar years before the intake year without 2020 and 2021" do
    assert_equal [2017, 2018, 2019, 2022, 2023, 2024, 2025, 2026], ProspectiveApplication.qualifying_years(2027)
    assert_equal [2016, 2017, 2018, 2019, 2022, 2023, 2024, 2025], ProspectiveApplication.qualifying_years(2026)
    assert_equal (2022..2031).to_a, ProspectiveApplication.qualifying_years(2032)
  end

  test "event qualification math excludes pandemic years and old events" do
    @application.events_attended = "2013;2014;2015;2020;2021;2023"

    assert_equal [2013, 2014, 2015, 2020, 2021, 2023], @application.all_events
    assert_equal [2013, 2014, 2015, 2023], @application.non_pandemic_events
    assert @application.have_pandemic_years?
    assert_equal [2023], @application.qualified_events
    assert_equal [2013, 2014, 2015], @application.old_events
    assert @application.qualified_event_year?
    assert @application.brc_experience_okay?
    assert_nil @application.experience_issue
  end

  test "the ten-calendar-year rule judges an application by its own year" do
    # 2026 application: 2016 qualifies, 2015 does not.
    @application.events_attended = "2016"
    assert @application.qualified_event_year?
    assert @application.brc_experience_okay?

    @application.events_attended = "2015"
    assert_not @application.qualified_event_year?
    assert_equal [2015], @application.old_events
    assert_equal "No qualifying event within the last 10 years", @application.experience_issue

    # 2027 application read while Current.year is 2026: judged against 2017..2026.
    next_year_app = ProspectiveApplication.new(email: "next@example.com", year: 2027, events_attended: "2016")
    assert_not next_year_app.qualified_event_year?
    assert_not next_year_app.brc_experience_okay?
    assert_equal [], next_year_app.qualified_events
    assert_equal [2016], next_year_app.old_events
    assert_equal "No qualifying event within the last 10 years", next_year_app.experience_issue

    next_year_app.events_attended = "2017"
    assert next_year_app.qualified_event_year?
    assert_equal [2017], next_year_app.qualified_events
    assert_equal [], next_year_app.old_events

    next_year_app.events_attended = "2026"
    assert next_year_app.qualified_event_year?
    assert_equal [2026], next_year_app.qualified_events

    # Pandemic years are never duplicated in old_events when they sit at the window edge.
    edge_app = ProspectiveApplication.new(email: "edge@example.com", year: 2030, events_attended: "2019;2020;2021")
    assert_equal [2019], edge_app.old_events
    assert edge_app.have_pandemic_years?
    assert_not edge_app.qualified_event_year?
  end

  test "pandemic-only attendance does not qualify" do
    application = prospective_application(:pending_unqualified)

    assert_not application.brc_experience_okay?
    assert_equal "NO QUALIFIED EVENT YEARS LISTED", application.experience_issue
  end

  test "events_attended treats None as blank" do
    @application.events_attended = "None"
    assert_equal "", @application.events_attended
    assert_empty @application.all_events
  end

  test "handles setter strips carriage returns and blank lines" do
    @application.handles = "Alpha\r\n\r\n  \nBravo\r\n"
    assert_equal "Alpha\nBravo", @application.handles
    assert_equal ["Alpha", "Bravo"], @application.handle_list
  end

  test "handle_list_issues flags the word ranger and punctuation" do
    @application.handles = "Dusty Ranger\nWow!"
    issues = @application.handle_list_issues
    assert_equal 2, issues.size
  end

  test "record_rejections stacks newest first and clears handles" do
    Current.person = person(:auditor_ranger)
    @application.record_rejections("Too on the nose")

    assert_equal "", @application.handles
    assert_equal 1, @application.rejected_handles.size
    rejection = @application.rejected_handles.first
    assert_equal ["Dusty Dawn", "Sparkle Pony"], rejection["handles"]
    assert_equal "Too on the nose", rejection["message"]
    assert_equal person(:auditor_ranger).id, rejection["rejected_by_id"]

    @application.handles = "Third Try"
    @application.record_rejections(nil)
    assert_equal ["Third Try"], @application.rejected_handles.first["handles"]
    assert_equal ["Dusty Dawn", "Sparkle Pony"], @application.rejected_handles.second["handles"]
  end

  test "screen_handles detects existing people and reservations" do
    application = prospective_application(:handle_check)
    HandleReservation.create!(handle: "Moonbeam", reservation_type: HandleReservation::RESERVATION_TYPE_RADIO_JARGON)

    application.screen_handles
    screened = application.screened_handles

    # "Test Ranger" normalizes to the active_ranger's callsign_normalized
    assert_equal person(:active_ranger).id, screened.first[:existing_person].id
    assert_not screened.first[:is_applicant]

    assert_equal "Moonbeam", screened.second[:handle]
    assert_nil screened.second[:existing_person]
    assert_equal 1, screened.second[:reserved_handles].size
  end

  test "screen_handles marks the applicant's own account" do
    application = prospective_application(:created_account)
    application.handles = "Test Ranger"
    application.screen_handles

    assert application.screened_handles.first[:is_applicant]
  end

  test "screen_handles does not treat missing BPGUIDs as a match" do
    holder = person(:prospective_ranger)
    assert_nil holder.bpguid

    application = ProspectiveApplication.create!(
      email: "web.applicant@example.com",
      year: 2026,
      handles: "FreshHandle\n#{holder.callsign}"
    )

    application.screen_handles
    free, taken = application.screened_handles

    assert_equal "FreshHandle", free[:handle]
    assert_nil free[:existing_person]
    assert_not free[:is_applicant]

    assert_equal holder.callsign, taken[:handle]
    assert_equal holder.id, taken[:existing_person].id
    assert_not taken[:is_applicant]
  end

  test "an application without a BPGUID or salesforce_id saves with NULL bpguid" do
    application = ProspectiveApplication.new(email: "web.new@example.com", year: 2026, bpguid: "   ")

    assert application.save, application.errors.full_messages.to_sentence
    assert_nil application.reload.bpguid
  end

  test "an application with a salesforce_id still requires a BPGUID" do
    application = ProspectiveApplication.new(
      email: "sf.missing@example.com",
      year: 2026,
      salesforce_id: "a01SF9999",
      bpguid: ""
    )

    assert_not application.valid?
    assert application.errors[:bpguid].any?
  end

  test "existing_account falls back to email and ignores unrelated nil-BPGUID accounts" do
    assert_nil person(:prospective_ranger).bpguid

    stranger = ProspectiveApplication.create!(email: "nobody.known@example.com", year: 2026)
    assert_nil stranger.bpguid_person
    assert_nil stranger.existing_account

    returning = ProspectiveApplication.create!(email: person(:prospective_ranger).email, year: 2026)
    assert_nil returning.bpguid_person
    assert_equal person(:prospective_ranger), returning.existing_account
  end

  test "blank_personal_info lists missing fields with country-aware state" do
    application = prospective_application(:pending_unqualified)

    fields = application.blank_personal_info
    assert_includes fields, "Street Address"
    assert_includes fields, "State"
    assert_includes fields, "Telephone number"
    assert application.personal_info_issues?

    assert_empty @application.blank_personal_info
    assert_not @application.personal_info_issues?
  end

  test "updating stamps updated_by and review columns and records an audit entry" do
    Current.person = person(:auditor_ranger)

    assert_difference -> { @application.audit_logs.count }, 1 do
      @application.update!(why_volunteer_review: ProspectiveApplication::WHY_VOLUNTEER_REVIEW_OKAY)
    end

    assert_equal person(:auditor_ranger).id, @application.updated_by_person_id
    assert_not_nil @application.updated_by_person_at
    assert_equal person(:auditor_ranger).id, @application.review_person_id
    assert_not_nil @application.reviewed_at

    log = @application.audit_logs.order(:created_at).last
    assert_equal "updated", log.action
    assert_equal %w[unreviewed okay], log.data["why_volunteer_review"]
    assert_not log.data.key?("updated_by_person_id")
  end

  test "the log's callsign map resolves assigned person ids" do
    Current.person = person(:auditor_ranger)
    @application.update!(assigned_person_id: person(:active_ranger).id)

    log = @application.audit_logs.order(:created_at).last
    assert_equal({ person(:active_ranger).id => "TestRanger" }, ProspectiveApplicationLog.callsign_map([log]))
  end

  test "destroy removes notes and audit logs" do
    assert_equal 2, @application.notes.count
    assert @application.audit_logs.any?

    @application.destroy!

    assert_equal 0, ProspectiveApplicationNote.where(prospective_application_id: @application.id).count
    assert_equal 0, ProspectiveApplicationLog.where(prospective_application_id: @application.id).count
  end

  test "personal_info validation context requires the PII fields" do
    application = prospective_application(:pending_unqualified)
    application.assign_attributes(street: "", phone: "")

    assert application.valid?
    assert_not application.valid?(:personal_info)
    assert application.errors[:street].any?
    assert application.errors[:phone].any?
    assert application.errors[:state].any?
  end

  test "a personal-info save holds the email to Person's address rule" do
    @application.email = "name@gmailcom"
    assert_not @application.valid?(:personal_info)
    assert_equal [I18n.t("errors.messages.email_invalid", attribute: "Email")], @application.errors[:email]

    @application.email = "invalid-email"
    assert_not @application.valid?(:personal_info)
    assert_equal [I18n.t("errors.messages.email_invalid", attribute: "Email")], @application.errors[:email], "told once"
  end

  # Accepted: the VC corrects an imported address before anything else on
  # that form saves. Import itself saves without the context.
  test "a stored email no mail could reach holds up every personal-info save" do
    @application.update_columns(email: "name@gmailcom")
    @application.reload.city = "Elsewhere"

    assert_not @application.save(context: :personal_info)
    assert_equal [I18n.t("errors.messages.email_invalid", attribute: "Email")], @application.errors[:email]

    assert @application.save, @application.errors.full_messages.to_sentence
    assert_equal "Elsewhere", @application.reload.city
  end

  test "search_for_applications handles each query form" do
    assert_equal [@application], ProspectiveApplication.search_for_applications("A-#{@application.id}")
    assert_equal [@application], ProspectiveApplication.search_for_applications("R-1001")
    assert_equal [@application], ProspectiveApplication.search_for_applications("alice.applicant@example.com")
    assert_includes ProspectiveApplication.search_for_applications("Alice Applicant"), @application
  end

  test "related_applications finds other records for the same bpguid" do
    other = @application.dup
    other.year = 2025
    other.save!

    assert_equal [other], @application.related_applications.to_a
  end

  test "related_applications on a no-BPGUID row matches by email only" do
    web = ProspectiveApplication.create!(email: "same.person@example.com", year: 2026)
    same_email_web = ProspectiveApplication.create!(email: "same.person@example.com", year: 2025)
    same_email_sf = ProspectiveApplication.create!(
      email: "same.person@example.com", year: 2024, salesforce_id: "a01SF2024", bpguid: "SF-GUID-2024"
    )
    ProspectiveApplication.create!(email: "other.person@example.com", year: 2026)

    assert_equal [same_email_sf, same_email_web], web.related_applications.to_a
  end

  test "related_applications on a BPGUID row matches by BPGUID or email" do
    same_bpguid = ProspectiveApplication.create!(
      email: "renamed@example.com", year: 2025, bpguid: @application.bpguid
    )
    same_email_web = ProspectiveApplication.create!(email: @application.email, year: 2024)
    ProspectiveApplication.create!(email: "unrelated@example.com", year: 2026)

    assert_equal [same_email_web, same_bpguid], @application.related_applications.to_a
  end

  test "status predicates and groupings" do
    assert @application.status_pending?
    assert_not @application.stop_status?
    assert_not @application.incomplete?

    @application.status = ProspectiveApplication::STATUS_REJECT_TOO_YOUNG
    assert @application.stop_status?

    @application.status = ProspectiveApplication::STATUS_MORE_HANDLES
    assert @application.held_status?
    assert @application.processing_callsign?

    @application.status = ProspectiveApplication::STATUS_REJECT_PRE_BONK
    assert @application.bonked?

    @application.status = ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY
    assert @application.status_hold_email_verify?
    assert @application.incomplete?
    assert_not @application.held_status?
    assert_not @application.stop_status?
    assert_equal "Email Verification", @application.status_label

    @application.status = ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION
    assert @application.status_hold_complete_application?
    assert @application.incomplete?
    assert_not @application.held_status?
    assert_not @application.stop_status?
    assert_equal "Completing Application", @application.status_label

    @application.status = ProspectiveApplication::STATUS_QUEUED
    assert @application.status_queued?
    assert_not @application.incomplete?
    assert_not @application.held_status?
    assert_not @application.stop_status?
    assert_equal "Queued", @application.status_label

    incomplete_group = ProspectiveApplication::STATUS_OPTIONS.assoc("Incomplete")
    assert_not_nil incomplete_group
    assert_equal [
      ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY,
      ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION
    ], incomplete_group.last.map(&:last)
  end

  test "experience_for_years derives none, brc1, and brc2 while ignoring pandemic years" do
    assert_equal ProspectiveApplication::EXPERIENCE_NONE, ProspectiveApplication.experience_for_years([])
    assert_equal ProspectiveApplication::EXPERIENCE_NONE, ProspectiveApplication.experience_for_years([2020, 2021])
    assert_equal ProspectiveApplication::EXPERIENCE_BRC1, ProspectiveApplication.experience_for_years([2024])
    assert_equal ProspectiveApplication::EXPERIENCE_BRC1, ProspectiveApplication.experience_for_years([2024, 2024, 2020])
    assert_equal ProspectiveApplication::EXPERIENCE_BRC2, ProspectiveApplication.experience_for_years([2019, 2024])
    assert_equal ProspectiveApplication::EXPERIENCE_BRC2, ProspectiveApplication.experience_for_years([2018, 2019, 2024])
  end

  test "email verification token works for 7 days and dies once status leaves email-verify or email changes" do
    application = ProspectiveApplication.create!(
      email: "Verify.Me@Example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY
    )
    assert_equal "verify.me@example.com", application.email

    token = application.email_verification_token
    assert_equal application, ProspectiveApplication.find_by_email_verification_token(token)
    assert_operator token.length, :<=, 64
    assert_nil ProspectiveApplication.find_by_email_verification_token("#{token}x")
    assert_nil ProspectiveApplication.find_by_email_verification_token(token.sub(/.\z/) { it == "A" ? "B" : "A" })
    assert_nil ProspectiveApplication.find_by_email_verification_token("")
    assert_nil ProspectiveApplication.find_by_email_verification_token(["not", "a", "string"])

    travel 6.days + 23.hours do
      assert_equal application, ProspectiveApplication.find_by_email_verification_token(token)
    end

    travel 7.days + 1.minute do
      assert_nil ProspectiveApplication.find_by_email_verification_token(token)
    end

    # Leaving email-verify kills the token immediately.
    application.update!(status: ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION)
    assert_nil ProspectiveApplication.find_by_email_verification_token(token)

    # Even a token generated on a non-email-verify row is refused.
    non_verify_token = application.email_verification_token
    assert_nil ProspectiveApplication.find_by_email_verification_token(non_verify_token)

    # Changing the email also kills an existing verification token.
    second = ProspectiveApplication.create!(
      email: "first@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY
    )
    second_token = second.email_verification_token
    second.update!(email: "second@example.com")
    assert_nil ProspectiveApplication.find_by_email_verification_token(second_token)
  end

  test "an anonymous save writes the model audit rows with no person_id and no uuid" do
    Current.reset
    assert_nil Current.person
    ActionLog.delete_all

    application = nil
    assert_difference "ActionLog.count", 1 do
      application = ProspectiveApplication.create!(
        email: "anonymous.applicant@example.com",
        year: 2026,
        status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY
      )
    end

    create_log = ActionLog.order(:id).last
    assert_equal "prospective-application-create", create_log.event
    assert_nil create_log.person_id
    assert_equal "", create_log.message
    assert_not create_log.data.key?("uuid")
    assert_no_match application.uuid, create_log.data.to_json

    assert_difference "ActionLog.count", 1 do
      application.update!(status: ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION)
    end

    update_log = ActionLog.order(:id).last
    assert_equal "prospective-application-update", update_log.event
    assert_nil update_log.person_id
    assert_equal %w[email-verify complete-application], update_log.data["status"]
    assert_not update_log.data.key?("uuid")
  end

  test "confirm_email! moves email-verify to complete-application with one link log row, and refuses once it has left" do
    application = ProspectiveApplication.create!(email: "confirm.me@example.com", year: 2026,
                                                 status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY)

    assert_difference "link_logs(application).count", 1 do
      assert application.confirm_email!
    end
    assert_equal ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION, application.reload.status
    log = link_logs(application).sole
    assert_equal({ "email" => "confirm.me@example.com" }, log.data)

    assert_no_difference "ProspectiveApplicationLog.count" do
      assert_equal false, application.confirm_email!
    end
    assert_equal ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION, application.reload.status
  end

  test "resend_email_verification! waits out the hour, then restarts it with a log row, and refuses once the status moved" do
    application = ProspectiveApplication.create!(email: "resend.me@example.com", year: 2026,
                                                 status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY,
                                                 email_verification_sent_at: 10.minutes.ago)

    assert_no_difference "ProspectiveApplicationLog.count" do
      assert_equal :cooldown, application.resend_email_verification!
    end

    application.update_column(:email_verification_sent_at, 2.hours.ago)
    assert_difference "verification_logs(application).count", 1 do
      assert_equal :sent, application.resend_email_verification!
    end
    assert_equal Current.time.to_i, application.reload.email_verification_sent_at.to_i
    log = verification_logs(application).sole
    assert_equal({ "email" => "resend.me@example.com" }, log.data)

    application.update!(status: ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION)
    assert_no_difference "ProspectiveApplicationLog.count" do
      assert_equal :status_changed, application.resend_email_verification!
    end
  end

  test "record_application_link_sent! logs a send once an hour" do
    application = ProspectiveApplication.create!(email: "link.me@example.com", year: 2026,
                                                 status: ProspectiveApplication::STATUS_PENDING)

    assert_difference "link_logs(application).count", 1 do
      assert application.record_application_link_sent!
    end
    log = link_logs(application).sole
    assert_equal({ "email" => "link.me@example.com" }, log.data)

    assert_no_difference "ProspectiveApplicationLog.count" do
      assert_equal false, application.record_application_link_sent!
    end

    travel 61.minutes
    Current.reset
    assert application.record_application_link_sent!
  end

  private

  def link_logs(application)
    application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_APPLICATION_LINK_SENT)
  end

  def verification_logs(application)
    application.audit_logs.where(action: ProspectiveApplicationLog::ACTION_EMAIL_VERIFICATION_SENT)
  end
end
