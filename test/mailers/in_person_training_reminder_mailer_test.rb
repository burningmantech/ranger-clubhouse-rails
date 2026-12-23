# frozen_string_literal: true

require "test_helper"

class InPersonTrainingReminderMailerTest < ActionMailer::TestCase
  include PersonTestFactory
  include EmailSuppressionTestHelper

  test "notify says what is missing, what follows, and where to sign up" do
    ranger = person(:active_ranger)
    mail = InPersonTrainingReminderMailer.notify(person: ranger, art: false)
    body = mail.body.to_s

    assert_equal [ranger.email], mail.to
    assert_equal [EmailAddresses::VOLUNTEER_COORDINATORS_TEAM], mail.from
    assert_equal "[Clubhouse] Action needed: Sign up for In-Person Training", mail.subject
    assert_includes body, "Hi #{ranger.desired_first_name},"
    assert_includes body, "You are signed up for one or more on-playa shifts."
    assert_includes body, "you will not be permitted to go on shift."
    assert_includes body, "No exceptions."
    assert_includes body, "/me/schedule/sign-ups/position/#{Position::TRAINING}"
    assert_not_includes body, "ART"
  end

  test "notify tells someone signed up for an ART that it does not count" do
    body = InPersonTrainingReminderMailer.notify(person: person(:active_ranger), art: true).body.to_s

    assert_includes body, "Your ART does not count as In-Person Training."
  end

  test "summary lists callsign, status, years as a Ranger and the latest of them" do
    veteran = create_person("Veteran", status: Person::INACTIVE_EXTENSION, years: [2019, 2025, 2022])
    newcomer = create_person("Newcomer")

    mail = InPersonTrainingReminderMailer.summary(people: [newcomer, veteran])

    assert_equal [EmailAddresses::VOLUNTEER_COORDINATORS_TEAM], mail.to
    assert_equal "[Clubhouse] 2 people have on-playa shifts but no In-Person Training sign-up", mail.subject

    page = Nokogiri::HTML(mail.body.to_s)
    rows = page.css("tbody tr").map { |row| row.css("td").map(&:text) }
    assert_equal [["Newcomer", "active", "0", "—"], ["Veteran", "inactive extension", "3", "2025"]], rows
    assert_equal ["/person/#{newcomer.id}", "/person/#{veteran.id}"],
                 page.css("tbody a").map { |link| URI(link["href"]).path }
  end

  test "summary names whoever the reminder cannot reach" do
    people = %w[Anvil Bellows Crucible].map { create_person(it) }
    assert_includes InPersonTrainingReminderMailer.summary(people:).body.to_s, "going to everyone listed here today."

    people.first(2).each { suppress_email(it.email) }
    body = InPersonTrainingReminderMailer.summary(people:).body.to_s

    assert_includes body, "going to everyone else listed here today."
    assert_includes body, "No reminder is going to Anvil, Bellows."
  end

  test "summary counts one person as one person" do
    mail = InPersonTrainingReminderMailer.summary(people: [person(:active_ranger)])

    assert_equal "[Clubhouse] 1 person has on-playa shifts but no In-Person Training sign-up", mail.subject
    assert_includes mail.body.to_s, "1 person is signed up for"
  end
end
