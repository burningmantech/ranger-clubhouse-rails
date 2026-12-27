# frozen_string_literal: true

require "test_helper"

class ProspectiveApplicationMailerTest < ActionMailer::TestCase
  setup do
    Setting.find_or_initialize_by(name: Setting::VOLUNTEER_APPLICATION_ENABLED).update!(value: "true")
  end

  test "every prospective application view renders" do
    app = prospective_application(:pending_qualified)
    app.update_columns(regional_callsign: "Regional Rex", regional_experience: "Ranged elsewhere",
                       approved_handle: "Dusty Dawn")

    %w[age_confirmation approved_callsign experience_confirmation more_handles pii_issue
       reject_regional reject_too_young reject_unqualified returning_ranger why_ranger_question].each do |name|
      klass = "ProspectiveApplication::#{name.camelize}Mailer".constantize
      mail = klass.notify(application: app, status: "pending", message_to_user: "A note")
      body = (mail.html_part || mail).body.to_s
      assert_no_match(/mj-/, body, "#{name} still emits MJML")
      assert_no_match(/<%/, body, "#{name} leaked raw ERB")
      assert_match(/Alice Applicant|Alice,/, body, "#{name} did not interpolate")
      assert_match(/<html/i, body, "#{name} missing layout")
    end

    assert_match(/Regional Rex/,
                 ProspectiveApplication::RrnCheckMailer.check(application: app, status: "pending").body.to_s)
    assert_match(/Hello/,
                 ProspectiveApplication::ApprovedReminderMailer.notify(applications: [app]).body.to_s)
    assert_match(/Hi there/,
                 ProspectiveApplication::SendEmailMailer.send_message(application: app, email_subject: "s",
                                                                     email_message: "Hi there").body.to_s)
    assert_match(/Reset Your Password/,
                 PasswordResetMailer.notify(person: person(:active_ranger), reset_token: "t").html_part.body.to_s)
  end

  test "the receipt carries every answer, escaped, the edit link and the coordinators' address" do
    application = ProspectiveApplication.create!(
      email: "queued.receipt@example.com", year: 2027, status: ProspectiveApplication::STATUS_QUEUED,
      events_attended: "2023;2024", why_volunteer: "<b>First</b> reason\nSecond reason",
      handles: "Dusty Fox\nO'Neil", known_rangers: "Firecracker", known_applicants: "",
      first_name: "Maya", last_name: "Sandstorm", street: "123 Playa Way", city: "Reno", state: "NV",
      postal_code: "89501", country: "US", phone: "+17755550199"
    )

    mail = ProspectiveApplication::ApplicationReceivedMailer.notify(application:)
    html = Nokogiri::HTML5.parse(mail.html_part.body.decoded)
    text = mail.text_part.body.decoded

    assert_equal ["queued.receipt@example.com"], mail.to
    assert_equal "We received your 2027 Black Rock Ranger application", mail.subject
    answers = html.css("table.data-table tr").to_h do |row|
      [row.at_css("th").text, row.at_css("td").children.reject { it.name == "br" }.map(&:text)]
    end
    assert_equal(
      {
        "Years Attended" => ["2024, 2023"],
        "Why Become a Ranger" => ["<b>First</b> reason", "Second reason"],
        "Callsigns" => ["Dusty Fox", "O'Neil"],
        "Rangers You Know" => ["Firecracker"],
        "Other Applicants You Know" => ["—"],
        "Legal Name" => ["Maya Sandstorm"],
        "Email" => ["queued.receipt@example.com"],
        "Mailing Address" => ["123 Playa Way", "Reno, NV 89501", "United States"],
        "Phone" => ["(775) 555-0199"]
      }, answers
    )
    answers.each { |label, lines| assert_includes text, "#{label}:\n#{lines.join("\n")}\n" }
    [html.text, text].each do |body|
      assert_includes body, "in March 2027"
      assert_includes body, "/volunteer/#{application.uuid}"
      assert_includes body, EmailAddresses::VOLUNTEER_COORDINATORS_TEAM
    end

    # Submitted while the cycle is open, it is processed now rather than in March.
    application.update!(status: ProspectiveApplication::STATUS_PENDING)
    pending = ProspectiveApplication::ApplicationReceivedMailer.notify(application:)
    assert_equal mail.subject, pending.subject
    [pending.html_part, pending.text_part].each do |part|
      body = Nokogiri::HTML5.parse(part.body.decoded).text.squish
      assert_includes body, "The Volunteer Coordinators will process your application."
      assert_includes body, "/volunteer/#{application.uuid}"
      assert_includes body, "Maya Sandstorm"
      assert_no_match(/March/, body)
    end

    # With the public page closed there is no link to give.
    Setting.find_by!(name: Setting::VOLUNTEER_APPLICATION_ENABLED).update!(value: "false")
    closed = ProspectiveApplication::ApplicationReceivedMailer.notify(application:)
    [closed.html_part, closed.text_part].each do |part|
      assert_no_match(%r{/volunteer/}, part.body.decoded)
      assert_includes part.body.decoded, "To change an answer, reply to this message."
    end
  end

  test "the pending email says what happens next and gives the coordinators' address" do
    mail = ProspectiveApplication::ApplicationPendingMailer.notify(application: prospective_application(:pending_qualified))

    assert_equal "Your 2026 Black Rock Ranger application is being processed", mail.subject
    [mail.html_part, mail.text_part].each do |part|
      body = Nokogiri::HTML5.parse(part.body.decoded).text.squish
      assert_includes body, "If there is an issue with your application, we will email you."
      assert_includes body, "If your application is accepted, we will email you further instructions."
      assert_includes body, EmailAddresses::VOLUNTEER_COORDINATORS_TEAM
    end
  end

  # The VC application's Mail Log section lists an application's mail by this.
  test "every email about an application is logged under it" do
    app = prospective_application(:pending_qualified)
    Setting.find_or_initialize_by(name: Setting::RRN_EMAIL).update!(value: "rrn@example.com")

    [
      ProspectiveApplication::MoreHandlesMailer.notify(application: app, status: "pending"),
      ProspectiveApplication::RrnCheckMailer.check(application: app, status: "pending"),
      ProspectiveApplication::SendEmailMailer.send_message(application: app, email_subject: "s", email_message: "Hi")
    ].each do |delivery|
      mail = delivery.deliver_now

      assert_equal [app.id], MailLog.where(message_id: mail.message_id).pluck(:prospective_application_id),
                   "#{delivery.message.delivery_handler.name} lost its application"
    end
  end

  # A returning applicant, or mail after the account was made: the address
  # belongs to an account, so the email shows on that person's Mail Log too.
  test "applicant mail to an address an account holds is logged under that person" do
    app = prospective_application(:pending_qualified)
    ranger = person(:active_ranger)
    app.update_columns(email: ranger.email)

    mail = ProspectiveApplication::MoreHandlesMailer.notify(application: app, status: "pending").deliver_now

    assert_equal [[ranger.id, app.id]], MailLog.where(message_id: mail.message_id)
                                               .pluck(:person_id, :prospective_application_id)
  end

  # The sandbox sends applicant mail to the address it names instead, so that
  # address's holder is who the row belongs to.
  test "sandboxed applicant mail is logged under whoever holds the sandbox address" do
    app = prospective_application(:pending_qualified)
    vc = person(:echelon_ranger)
    Setting.find_or_initialize_by(name: Setting::PROSPECTIVE_APPLICATION_MAIL_SANDBOX).update!(value: vc.email)

    mail = ProspectiveApplication::MoreHandlesMailer.notify(application: app, status: "pending").deliver_now

    assert_equal [[vc.email, vc.id, app.id]], MailLog.where(message_id: mail.message_id)
                                                     .pluck(:to_email, :person_id, :prospective_application_id)
  end

  test "experience confirmation and reject unqualified templates state the ten-calendar-year rule without assuming a Burner Profile" do
    app = prospective_application(:pending_unqualified)

    confirm_mail = ProspectiveApplication::ExperienceConfirmationMailer.notify(
      application: app, status: ProspectiveApplication::STATUS_HOLD_QUALIFICATION_ISSUE
    )
    confirm_body = (confirm_mail.html_part || confirm_mail).body.to_s
    assert_includes confirm_body, "last 10 calendar years"
    assert_no_match(/last 10 events/i, confirm_body)

    # Pandemic-only attendance: mentions 2020/2021 without referencing a Burner Profile.
    pandemic_body = ProspectiveApplication::RejectUnqualifiedMailer.notify(
      application: app, status: ProspectiveApplication::STATUS_REJECT_UNQUALIFIED
    ).body.to_s
    assert_includes pandemic_body, "ten calendar years"
    assert_includes pandemic_body, "2020 and/or 2021"
    assert_no_match(/Burner Profile|Burning Man Profile/i, pandemic_body)

    # Experience "none" with an old event (2016 on a 2027 app): lists the old year
    # instead of falsely claiming the applicant has never been to Burning Man.
    old_event_app = ProspectiveApplication.new(
      id: 999, year: 2027, first_name: "Casey", last_name: "Dust",
      email: "casey.dust@example.com", experience: ProspectiveApplication::EXPERIENCE_NONE,
      events_attended: "2016"
    )
    old_event_body = ProspectiveApplication::RejectUnqualifiedMailer.notify(
      application: old_event_app, status: ProspectiveApplication::STATUS_REJECT_UNQUALIFIED
    ).body.to_s
    assert_no_match(/never been to Burning Man/i, old_event_body)
    assert_includes old_event_body, "2016"
    assert_no_match(/Burner Profile|Burning Man Profile/i, old_event_body)

    # Experience "none" with no events listed at all: says they indicated never attending.
    never_app = ProspectiveApplication.new(
      id: 998, year: 2027, first_name: "River", last_name: "New",
      email: "river.new@example.com", experience: ProspectiveApplication::EXPERIENCE_NONE,
      events_attended: ""
    )
    never_body = ProspectiveApplication::RejectUnqualifiedMailer.notify(
      application: never_app, status: ProspectiveApplication::STATUS_REJECT_UNQUALIFIED
    ).body.to_s
    assert_includes never_body, "never been to Burning Man"
    assert_no_match(/Burner Profile|Burning Man Profile/i, never_body)
  end

  test "application_values exposes url when a uuid exists and nil without raising when absent" do
    with_uuid = ProspectiveApplication.create!(email: "with.uuid@example.com", year: 2026)
    without_uuid = prospective_application(:pending_qualified)
    assert_nil without_uuid.uuid

    mailer = ProspectiveApplicationMailer.new
    assert_equal "http://example.com/volunteer/#{with_uuid.uuid}",
                 mailer.send(:application_values, with_uuid)[:url]
    assert_nil mailer.send(:application_values, without_uuid)[:url]

    # While the public page is closed the link would open "Applications Are
    # Closed", so no email carries it.
    Setting.find_by!(name: Setting::VOLUNTEER_APPLICATION_ENABLED).update!(value: "false")
    assert_nil mailer.send(:application_values, with_uuid)[:url]
  end

  test "email verification mailer withholds its body from the mail log, hides links from the subject, and obeys the sandbox" do
    application = ProspectiveApplication.create!(
      email: "verify.mailer@example.com",
      year: 2027,
      status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY
    )

    mail = ProspectiveApplication::EmailVerificationMailer.notify(application:).deliver_now

    assert_equal [application.email], mail.to
    assert_equal [EmailAddresses::VOLUNTEER_COORDINATORS_TEAM], mail.from
    assert_includes mail.html_part.body.to_s, "/volunteer/confirm/"
    assert_includes mail.text_part.body.to_s, "/volunteer/confirm/"
    assert_no_match application.uuid, mail.html_part.body.to_s
    assert_no_match application.uuid, mail.text_part.body.to_s

    row = MailLog.find_by!(message_id: mail.message_id)
    assert_equal application.id, row.prospective_application_id
    assert row.body_withheld?
    assert_nil MailLog.where(id: row.id).pick(:body)

    # Even if an Admin rewrites the subject to reference confirm_url or application.url,
    # neither value is exposed to the subject renderer.
    template = MailTemplate.find_by!(tag: "prospective_application/email_verification_mailer/notify")
    assert template.withheld_from_mail_log?
    template.update!(subject: "Confirm {{ confirm_url }} {{ application.url }} {{ year }}")

    edited_mail = ProspectiveApplication::EmailVerificationMailer.notify(application:).deliver_now
    assert_equal "Confirm   2027", edited_mail.subject
    assert_no_match %r{/volunteer/}, edited_mail.subject
    assert_no_match application.uuid, edited_mail.subject

    # Obeys PROSPECTIVE_APPLICATION_MAIL_SANDBOX.
    Setting.find_or_initialize_by(name: Setting::PROSPECTIVE_APPLICATION_MAIL_SANDBOX).update!(value: "sandbox@example.com")
    sandboxed = ProspectiveApplication::EmailVerificationMailer.notify(application:).deliver_now
    assert_equal ["sandbox@example.com"], sandboxed.to
  end

  test "application link mailer keeps its body in the mail log, links to /volunteer/:uuid, and obeys the sandbox" do
    application = ProspectiveApplication.create!(
      email: "link.mailer@example.com",
      year: 2027,
      status: ProspectiveApplication::STATUS_HOLD_COMPLETE_APPLICATION
    )

    mail = ProspectiveApplication::ApplicationLinkMailer.notify(application:).deliver_now

    assert_equal [application.email], mail.to
    assert_equal [EmailAddresses::VOLUNTEER_COORDINATORS_TEAM], mail.from
    expected_url = "http://example.com/volunteer/#{application.uuid}"
    assert_includes mail.html_part.body.to_s, expected_url
    assert_includes mail.text_part.body.to_s, expected_url

    row = MailLog.find_by!(message_id: mail.message_id)
    assert_equal application.id, row.prospective_application_id
    assert_not row.body_withheld?
    assert_includes row.body, expected_url

    template = MailTemplate.find_by!(tag: "prospective_application/application_link_mailer/notify")
    assert_not template.withheld_from_mail_log?

    Setting.find_or_initialize_by(name: Setting::PROSPECTIVE_APPLICATION_MAIL_SANDBOX).update!(value: "sandbox@example.com")
    sandboxed = ProspectiveApplication::ApplicationLinkMailer.notify(application:).deliver_now
    assert_equal ["sandbox@example.com"], sandboxed.to
  end

  test "the four hold emails print the link in HTML and text for a row with a UUID, omit it without a UUID, and stay in the mail log" do
    with_uuid = ProspectiveApplication.create!(
      first_name: "Maya",
      last_name: "Sandstorm",
      email: "hold.uuid@example.com",
      year: 2026,
      street: "",
      phone: ""
    )
    expected_url = "http://example.com/volunteer/#{with_uuid.uuid}"

    without_uuid = prospective_application(:pending_unqualified)
    assert_nil without_uuid.uuid

    [
      [ProspectiveApplication::ExperienceConfirmationMailer, ProspectiveApplication::STATUS_HOLD_QUALIFICATION_ISSUE],
      [ProspectiveApplication::PiiIssueMailer, ProspectiveApplication::STATUS_HOLD_PII_ISSUE],
      [ProspectiveApplication::WhyRangerQuestionMailer, ProspectiveApplication::STATUS_HOLD_WHY_RANGER_QUESTION],
      [ProspectiveApplication::MoreHandlesMailer, ProspectiveApplication::STATUS_MORE_HANDLES]
    ].each do |mailer_class, status|
      mail_with = mailer_class.notify(
        application: with_uuid,
        status:,
        message_to_user: "Please tell us a little more."
      ).deliver_now

      html_with = mail_with.html_part.body.to_s
      text_with = mail_with.text_part.body.to_s
      assert_includes html_with, expected_url, "#{mailer_class} missing link in HTML"
      assert_includes html_with, %(class="btn"), "#{mailer_class} missing button markup"
      assert_includes text_with, expected_url, "#{mailer_class} missing link in text"
      assert_no_match(/Reply to this message with/i, html_with)
      assert_no_match(/Reply to this message with/i, text_with)
      assert_no_match(/<p>/i, text_with, "#{mailer_class} leaked HTML tags into text part")

      row = MailLog.find_by!(message_id: mail_with.message_id)
      assert_equal with_uuid.id, row.prospective_application_id
      assert_not row.body_withheld?
      assert_includes row.body, expected_url

      mail_without = mailer_class.notify(
        application: without_uuid,
        status:,
        message_to_user: "Please tell us a little more."
      ).deliver_now

      html_without = mail_without.html_part.body.to_s
      text_without = mail_without.text_part.body.to_s
      assert_no_match(%r{/volunteer/}, html_without, "#{mailer_class} printed link without UUID")
      assert_no_match(%r{/volunteer/}, text_without, "#{mailer_class} printed text link without UUID")
      assert_no_match(/href=""/, html_without, "#{mailer_class} printed empty href without UUID")
    end
  end
end
