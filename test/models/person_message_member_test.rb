# frozen_string_literal: true

require "test_helper"

# The member model (.scratch/messaging-rework/member-model-plan.md): every way
# a message is made or marked writes its thread's member rows, which hold each
# person's read and archive state. Sending through the mailbox, Archive and an
# RBS copy are checked where they are tested (Me::MessagesControllerTest,
# RbsTest).
class PersonMessageMemberTest < ActiveSupport::TestCase
  include GroupMessageTestHelper

  setup do
    @author = person(:active_ranger)
    @other = person(:ranger_with_custom_gender)
  end

  test "a one-to-one message: its recipient has never read it, its sender has" do
    top = letter(@author, to: @other)

    assert_equal({ @other.id => nil, @author.id => top.id }, watermarks(top))
  end

  test "a note to self is one member, who has read it" do
    top = letter(@author, to: @author)

    assert_equal({ @author.id => top.id }, watermarks(top))
  end

  test "a walk-up, from no sender person, has its recipient alone" do
    top = PersonMessage.create!(person: @other, creator_person: @author, sender_type: PersonMessage::SENDER_TYPE_OTHER,
                                message_from: "Outpost 3", subject: "Lost radio", body: "Left at the window.")

    assert_equal({ @other.id => nil }, watermarks(top))
  end

  test "a reply adds no member, and is unread for the other party" do
    top = letter(@author, to: @other)
    top.mark_thread_read!(@other.id)

    assert_no_difference -> { PersonMessageMember.count } do
      letter(@other, to: @author, reply_to: top)
    end
    assert_includes PersonMessage.unread_for_person(@author.id), top
    assert_not_includes PersonMessage.unread_for_person(@other.id), top
  end

  test "Mark Read reads the member through the rows shown, and Mark Unread puts it before the other party's newest" do
    top = letter(@author, to: @other)
    reply = letter(@other, to: @author, reply_to: top)

    assert_equal true, top.reload.toggle_thread_read!(@author.id)
    assert_equal reply.id, watermarks(top)[@author.id]

    assert_equal false, top.reload.toggle_thread_read!(@author.id)
    assert_equal reply.id - 1, watermarks(top)[@author.id]
  end

  test "Mark Unread on a thread nobody has answered makes it never read" do
    top = letter(@author, to: @other)

    assert_equal false, top.toggle_thread_read!(@author.id)
    assert_nil watermarks(top)[@author.id]
    assert_includes PersonMessage.unread_for_person(@author.id), top
  end

  test "a group top's author has read it through its id" do
    top = create_group_thread(@author, @other)

    assert_equal({ @author.id => top.id, @other.id => nil }, watermarks(top))
  end

  test "mark_delivered! records the row, time and volunteer without touching last_read_message_id, and unmark_delivered! clears all three" do
    volunteer = person(:plate_collision_ranger)
    top = letter(@author, to: @other)
    member = top.member(@other.id)
    delivered_at = Time.zone.local(2026, 8, 30, 14, 2, 0)

    travel_to(delivered_at) { member.mark_delivered!(top, by: volunteer) }
    member.reload
    assert_equal top.id, member.last_delivered_message_id
    assert_equal delivered_at, member.delivered_at
    assert_equal volunteer, member.delivered_by_person
    assert_nil member.last_read_message_id

    member.unmark_delivered!
    member.reload
    assert_nil member.last_delivered_message_id
    assert_nil member.delivered_at
    assert_nil member.delivered_by_person_id
    assert_nil member.last_read_message_id
  end

  test "a second mark_delivered! at the same or older row keeps the first volunteer and time, and a newer row updates them" do
    first_volunteer = person(:plate_collision_ranger)
    second_volunteer = person(:echelon_ranger)
    top = letter(@author, to: @other)
    reply = letter(@author, to: @other, reply_to: top)
    later = letter(@author, to: @other, reply_to: top)
    member = top.member(@other.id)
    first_time = Time.zone.local(2026, 8, 30, 14, 2, 0)
    second_time = Time.zone.local(2026, 8, 30, 14, 15, 0)
    third_time = Time.zone.local(2026, 8, 30, 14, 30, 0)

    travel_to(first_time) { member.mark_delivered!(reply, by: first_volunteer) }
    travel_to(second_time) do
      member.mark_delivered!(reply, by: second_volunteer)
      member.mark_delivered!(top, by: second_volunteer)
    end
    member.reload
    assert_equal reply.id, member.last_delivered_message_id
    assert_equal first_time, member.delivered_at
    assert_equal first_volunteer, member.delivered_by_person

    travel_to(third_time) { member.mark_delivered!(later, by: second_volunteer) }
    member.reload
    assert_equal later.id, member.last_delivered_message_id
    assert_equal third_time, member.delivered_at
    assert_equal second_volunteer, member.delivered_by_person
  end

  test "a second press on a stale member copy keeps the first volunteer and time" do
    first_volunteer = person(:plate_collision_ranger)
    second_volunteer = person(:echelon_ranger)
    top = letter(@author, to: @other)
    first_copy = PersonMessageMember.find_by!(person_message: top, person: @other)
    second_copy = PersonMessageMember.find(first_copy.id)
    first_time = Time.zone.local(2026, 8, 30, 14, 2, 0)
    second_time = Time.zone.local(2026, 8, 30, 14, 15, 0)

    travel_to(first_time) { first_copy.mark_delivered!(top, by: first_volunteer) }
    travel_to(second_time) { second_copy.mark_delivered!(top, by: second_volunteer) }

    first_copy.reload
    assert_equal top.id, first_copy.last_delivered_message_id
    assert_equal first_time, first_copy.delivered_at
    assert_equal first_volunteer, first_copy.delivered_by_person
  end

  test "a second press after the recipient's own reply keeps the first volunteer, and after another's reply records the new one" do
    first_volunteer = person(:plate_collision_ranger)
    second_volunteer = person(:echelon_ranger)
    top = letter(@author, to: @other)
    first_time = Time.zone.local(2026, 8, 30, 14, 2, 0)
    second_time = Time.zone.local(2026, 8, 30, 14, 15, 0)
    third_time = Time.zone.local(2026, 8, 30, 14, 30, 0)

    travel_to(first_time) { top.mark_thread_delivered!(@other.id, by: first_volunteer) }
    letter(@other, to: @author, reply_to: top)
    travel_to(second_time) { top.reload.mark_thread_delivered!(@other.id, by: second_volunteer) }

    member = top.reload.member(@other.id)
    assert_equal top.id, member.last_delivered_message_id
    assert_equal first_time, member.delivered_at
    assert_equal first_volunteer, member.delivered_by_person

    reply = letter(@author, to: @other, reply_to: top)
    travel_to(third_time) { top.reload.mark_thread_delivered!(@other.id, by: second_volunteer) }

    member = top.reload.member(@other.id)
    assert_equal reply.id, member.last_delivered_message_id
    assert_equal third_time, member.delivered_at
    assert_equal second_volunteer, member.delivered_by_person
  end

  private

  def letter(sender, to:, reply_to: nil)
    PersonMessage.create!(person: to, sender_person: sender, creator_person: sender, reply_to:, subject: "Radios",
                          body: "Who has them?", sender_type: PersonMessage::SENDER_TYPE_PERSON)
  end

  # Each member's last_read_message_id, by person id, as saved.
  def watermarks(top) = PersonMessageMember.where(person_message: top).pluck(:person_id, :last_read_message_id).to_h
end
