# frozen_string_literal: true

# Validates the email step of Part 2 (Confirm Email) of the public volunteer
# application. Normalizes the address the way Person does, enforces the
# Clubhouse's sendable rule up front (since no later page can fix a bad email),
# and reuses RegisterForm's sum question to slow down automated submissions.
class VolunteerEmailForm
  include ActiveModel::Model
  include ActiveModel::Attributes

  EMAIL_MAX_LENGTH = 255

  attribute :email, :string
  attribute :human_answer, :string

  validates :email,
            presence: { message: "Enter your email address." },
            length: { maximum: EMAIL_MAX_LENGTH,
                      message: "Email address must be #{EMAIL_MAX_LENGTH} characters or fewer." }
  validate :email_is_sendable
  validate :human_answer_is_right

  def email=(value)
    super(value.nil? ? nil : value.to_s.strip.downcase)
  end

  private

  def email_is_sendable
    return if email.blank?
    return if EmailAddresses.sendable?(email)

    errors.add(:email, Person::EMAIL_MESSAGE)
  end

  def human_answer_is_right
    answer = human_answer.to_s.strip
    return if answer.match?(/\A\d+\z/) && answer.to_i == RegisterForm::HUMAN_ANSWER

    errors.add(:human_answer, "The answer to \"#{RegisterForm::HUMAN_QUESTION}\" is not right. Enter the number.")
  end
end
