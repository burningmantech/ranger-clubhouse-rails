# frozen_string_literal: true

require "test_helper"

class CheetahCubGraduationMailerTest < ActionMailer::TestCase
  include PersonTestFactory

  test "notify congratulates the Cub, thanks them, and takes replies at the Mentor cadre" do
    person = create_person("Marmot")

    mail = CheetahCubGraduationMailer.notify(person:)

    assert_equal [person.email], mail.to
    assert_equal "Ranger Mentor Cadre <#{EmailAddresses::DO_NOT_REPLY}>", mail[:from].to_s
    assert_equal [EmailAddresses::MENTOR_CADRE], mail.reply_to
    assert_equal "Welcome back, Marmot: you are an active Ranger again", mail.subject

    body = mail.body.to_s
    assert_includes body, "Congratulations!"
    assert_includes body, "restored your Ranger status"
    assert_includes body, "Thank you for your service to Black Rock City."
  end
end
