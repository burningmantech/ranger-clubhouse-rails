# frozen_string_literal: true

require "test_helper"

class AccountNoticeMailerTest < ActionMailer::TestCase
  setup do
    @person = person(:active_ranger)
  end

  test "a register attempt goes to the holder and says no second account was opened" do
    mail = AccountNoticeMailer.register_attempt(person: @person)

    assert_equal [@person.email], mail.to
    assert_equal "Your email address was used to register for a Ranger Clubhouse account", mail.subject
    [mail.text_part.body.to_s, mail.html_part.body.to_s].each do |body|
      assert_includes body, "Hi #{@person.desired_first_name}"
      assert_includes body, "no second account was opened"
      assert_no_match(/https?:/, body.gsub(/mailto:\S+/, ""), "no link that signs anyone in")
    end
  end

  test "a volunteer attempt tells a Ranger, an applicant and anyone else what to do next" do
    {
      person(:active_ranger) => "You are already a Black Rock Ranger",
      person(:prospective_ranger) => "You are already a Black Rock Ranger applicant",
      person(:bonked_ranger) => "or write to the Ranger Volunteer"
    }.each do |holder, expected|
      mail = AccountNoticeMailer.volunteer_attempt(person: holder)

      assert_equal [holder.email], mail.to
      assert_includes mail.text_part.body.to_s, expected
      assert_includes mail.html_part.body.to_s, expected
    end
  end

  test "an email change goes to the old address and says who made it" do
    mail = AccountNoticeMailer.email_changed(person: @person, old_email: "old@example.com", by_you: false)

    assert_equal ["old@example.com"], mail.to
    assert_equal "The email address on your Ranger Clubhouse account was changed", mail.subject
    assert_includes mail.text_part.body.to_s, "by someone other than you"

    mine = AccountNoticeMailer.email_changed(person: @person, old_email: "old@example.com", by_you: true)
    assert_includes mine.text_part.body.to_s, "changed from your own account"
  end
end
