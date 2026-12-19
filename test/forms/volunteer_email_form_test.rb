# frozen_string_literal: true

require "test_helper"

class VolunteerEmailFormTest < ActiveSupport::TestCase
  test "strips and lower-cases the email address" do
    form = VolunteerEmailForm.new(email: "  New.Applicant@Example.COM  ", human_answer: RegisterForm::HUMAN_ANSWER.to_s)

    assert_equal "new.applicant@example.com", form.email
    assert form.valid?, form.errors.full_messages.join(" ")
  end

  test "requires an email address with a whole-sentence message" do
    form = VolunteerEmailForm.new(email: "   ", human_answer: RegisterForm::HUMAN_ANSWER.to_s)

    assert_not form.valid?
    assert_equal ["Enter your email address."], form.errors[:email]
  end

  test "refuses addresses that fail EmailAddresses.sendable? with a message that names the field and says the fix" do
    expected = I18n.t("errors.messages.email_invalid", attribute: "Email address")

    ["not-an-email", "name@gmailcom", ".lead@example.com", "a..b@example.com", "user@host.c"].each do |bad|
      form = VolunteerEmailForm.new(email: bad, human_answer: RegisterForm::HUMAN_ANSWER.to_s)

      assert_not form.valid?, "expected #{bad.inspect} to be rejected"
      assert_equal [expected], form.errors[:email], "unexpected message for #{bad.inspect}"
    end
  end

  test "refuses emails longer than 255 characters" do
    long_email = "#{"a" * 245}@example.com"
    form = VolunteerEmailForm.new(email: long_email, human_answer: RegisterForm::HUMAN_ANSWER.to_s)

    assert_not form.valid?
    assert_includes form.errors[:email].first, "255 characters"
  end

  test "requires the exact numeric answer to the sum question" do
    ["", "34", "thirty five", "#{RegisterForm::HUMAN_ANSWER}!"].each do |bad|
      form = VolunteerEmailForm.new(email: "person@example.com", human_answer: bad)

      assert_not form.valid?, "expected #{bad.inspect} to be rejected"
      assert_includes form.errors[:human_answer].first, RegisterForm::HUMAN_QUESTION
      assert_includes form.errors[:human_answer].first, "Enter the number."
    end

    ok = VolunteerEmailForm.new(email: "person@example.com", human_answer: " #{RegisterForm::HUMAN_ANSWER} ")
    assert ok.valid?, ok.errors.full_messages.join(" ")
  end
end
