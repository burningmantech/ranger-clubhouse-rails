# frozen_string_literal: true

require "test_helper"

class CheetahCubGraduationJobTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper
  include PersonTestFactory

  setup do
    ActionMailer::Base.deliveries.clear
    @person = create_person("Marmot")
  end

  test "perform congratulates someone who is active" do
    assert_emails 1 do
      CheetahCubGraduationJob.perform_now(@person.id, person(:auditor_ranger).id)
    end

    mail = ActionMailer::Base.deliveries.last
    assert_equal [@person.email], mail.to
    assert_includes mail.body.to_s, "Thank you for your service to Black Rock City."
  end

  # The wait before this job runs is there so a graduation can be undone.
  test "perform sends nothing when the status is no longer active" do
    @person.update_columns(status: Person::RETIRED)

    assert_emails 0 do
      CheetahCubGraduationJob.perform_now(@person.id)
    end
  end

  test "perform sends nothing for an account that is gone or has no address" do
    assert_emails 0 do
      CheetahCubGraduationJob.perform_now(0)
    end

    @person.update_columns(email: "")
    assert_emails 0 do
      CheetahCubGraduationJob.perform_now(@person.id)
    end
  end
end
