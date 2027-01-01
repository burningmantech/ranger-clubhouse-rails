# frozen_string_literal: true

require "test_helper"

# The form restates a year's verdict on every Alpha row, auditing each one; its
# Alpha-only scope keeps another mentee position's walk for the same year out of
# the overwrite.
class PersonMentorStatusFormTest < ActiveSupport::TestCase
  include AlphaPositionTestHelper

  YEAR = 2026

  setup do
    setup_alpha_position
    setup_cheetah_cub_position
  end

  test "a status change restates the Alpha walk and leaves another position's walk that year alone" do
    mentee = person(:alpha_ranger)
    mentor = person(:active_ranger)
    alpha = PersonMentor.create!(person: mentee, mentor:, mentor_year: YEAR, status: PersonMentor::STATUS_PENDING)
    cub = PersonMentor.create!(person: mentee, mentor:, mentor_year: YEAR, position_id: Position::CHEETAH_CUB,
                               status: PersonMentor::STATUS_PASS)

    form = PersonMentorStatusForm.new(person: mentee, mentor_year: YEAR, status: PersonMentor::STATUS_BONK)

    assert form.save(actor: mentor)
    assert_equal PersonMentor::STATUS_BONK, alpha.reload.status
    assert_equal PersonMentor::STATUS_PASS, cub.reload.status
  end

  test "a status change writes an audit row naming the actor" do
    mentee = person(:alpha_ranger)
    mentor = person(:active_ranger)
    alpha = PersonMentor.create!(person: mentee, mentor:, mentor_year: YEAR, status: PersonMentor::STATUS_PASS)

    form = PersonMentorStatusForm.new(person: mentee, mentor_year: YEAR, status: PersonMentor::STATUS_BONK)

    assert_difference -> { ActionLog.where(event: "person-mentor-update").count }, 1 do
      assert form.save(actor: mentor)
    end
    log = ActionLog.where(event: "person-mentor-update").order(:id).last
    assert_equal mentor.id, log.person_id
    assert_equal mentee.id, log.target_person_id
    assert_equal [PersonMentor::STATUS_PASS, PersonMentor::STATUS_BONK], log.data["status"]
    assert_equal alpha.id, log.data["id"]
  end

  # The form's own list refuses an ART-only verdict before any Alpha row is touched.
  test "an ART-only verdict is refused, and the Alpha walk keeps its status" do
    mentee = person(:alpha_ranger)
    mentor = person(:active_ranger)
    alpha = PersonMentor.create!(person: mentee, mentor:, mentor_year: YEAR, status: PersonMentor::STATUS_PENDING)

    form = PersonMentorStatusForm.new(person: mentee, mentor_year: YEAR, status: PersonMentor::STATUS_ABSTAIN)

    assert_not form.save(actor: mentor)
    assert_equal ["Status is not included in the list."], form.errors[:status]
    assert_equal PersonMentor::STATUS_PENDING, alpha.reload.status
  end

  test "pending is refused: a year set back to pending would leave Person › Mentoring with no form" do
    mentee = person(:alpha_ranger)
    mentor = person(:active_ranger)
    alpha = PersonMentor.create!(person: mentee, mentor:, mentor_year: YEAR, status: PersonMentor::STATUS_PASS)

    form = PersonMentorStatusForm.new(person: mentee, mentor_year: YEAR, status: PersonMentor::STATUS_PENDING)

    assert_not form.save(actor: mentor)
    assert_equal PersonMentor::STATUS_PASS, alpha.reload.status
  end
end
