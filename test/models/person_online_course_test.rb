# frozen_string_literal: true

require "test_helper"

class PersonOnlineCourseTest < ActiveSupport::TestCase
  test "a record pointing at no course (id 0, or a deleted one) still validates" do
    poc = PersonOnlineCourse.new(person: person(:active_ranger), online_course_id: 0, year: 2026)

    assert poc.valid?, poc.errors.full_messages.to_sentence
  end
end
