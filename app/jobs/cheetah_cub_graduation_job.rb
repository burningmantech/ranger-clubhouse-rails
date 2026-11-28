# frozen_string_literal: true

# Congratulates a Cheetah Cub on being restored to active status.
#
# Held back on purpose (CheetahCubs::CONGRATULATE_AFTER): a graduation made
# by mistake is undone by changing the status back, and the status is read
# again here, so an undone one sends nothing.
class CheetahCubGraduationJob < ApplicationJob
  # Ids, not records: an account deleted during the wait then skips the email
  # instead of failing the job as it is read back.
  #
  # @param person_id [Integer] who graduated
  # @param sender_id [Integer, nil] who graduated them, for the mail log
  def perform(person_id, sender_id = nil)
    person = Person.find_by(id: person_id)
    return unless person&.status == Person::ACTIVE && person.email.present?

    CheetahCubGraduationMailer.with(sender_id:).notify(person:).deliver_now
  end
end
