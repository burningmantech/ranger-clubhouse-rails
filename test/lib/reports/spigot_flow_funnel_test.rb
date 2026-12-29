# frozen_string_literal: true

require "test_helper"

class SpigotFlowFunnelTest < ActiveSupport::TestCase
  setup do
    @prospective = entry(:prospective_ranger)
    @alpha = entry(:alpha_ranger)
    @active = entry(:active_ranger)
  end

  test "each milestone counts who reached it and compares it with the one above" do
    funnel = funnel_of(
      "2030-03-01" => { imported: [nameless, @prospective, @alpha], created: [@prospective, @alpha] },
      "2030-03-02" => { first_login: [@alpha] }
    )

    assert_equal SpigotFlowFunnel::STAGES, funnel.steps.map(&:stage)
    imported, created, first_login = funnel.steps
    assert_equal [3, nil], [imported.reached, imported.previous]
    assert_equal [2, 3, -1, 67], [created.reached, created.previous, created.change, created.share_of(3)]
    assert_equal [1, 2], [first_login.reached, first_login.previous]
  end

  test "a person is listed once, at the furthest milestone they reached" do
    funnel = funnel_of(
      "2030-03-01" => { imported: [@prospective, @alpha], created: [@prospective, @alpha] },
      "2030-03-02" => { first_login: [@prospective, @alpha] },
      "2030-03-09" => { dropped: [@alpha] }
    )

    assert_equal [[], []], stopped(funnel, :created)
    assert_equal [[@prospective], [@alpha]], stopped(funnel, :first_login)
    assert_equal 1, funnel.waiting_count
  end

  # Someone mentored without an Alpha sign-up is Active, not stuck at Trained.
  test "only a current applicant is waiting" do
    funnel = funnel_of("2030-03-01" => { imported: [@active], created: [@active], training_passed: [@active] })

    assert_equal [[], []], stopped(funnel, :training_passed)
  end

  test "no one waits at the first or the last milestone" do
    funnel = funnel_of("2030-03-01" => { imported: [nameless, @alpha], created: [@alpha], alpha_signups: [@alpha] })

    assert_equal [nil, nil], stopped(funnel, :imported)
    assert_equal [nil, []], stopped(funnel, :alpha_signups)
    assert_equal 0, funnel.waiting_count
  end

  test "a created application without an account is counted but listed nowhere" do
    funnel = funnel_of("2030-03-01" => { imported: [nameless], created: [nameless] })

    assert_equal 1, step(funnel, :created).reached
    assert_equal [[], []], stopped(funnel, :created)
  end

  test "a milestone the year has no record of is left out, and the next compares with the one above it" do
    funnel = funnel_of(
      "2018-03-01" => { imported: [@prospective, @alpha], created: [@prospective, @alpha] },
      "2018-03-04" => { photo_approved: [@alpha] }
    )

    assert_equal [:first_login], funnel.unrecorded
    assert_equal %i[imported created photo_approved online_trained], funnel.steps.first(4).map(&:stage)
    photo = step(funnel, :photo_approved)
    assert_equal [2, 3], [photo.previous, photo.typical_wait]
  end

  test "the typical wait is the median number of days from the milestone above" do
    third = { id: 3, callsign: "Third" }
    out_of_order = { id: 4, callsign: "Early" }
    everyone = [@prospective, @alpha, third, out_of_order]
    funnel = funnel_of(
      "2030-02-27" => { first_login: [out_of_order] },
      "2030-02-28" => { imported: everyone, created: everyone },
      "2030-03-01" => { first_login: [@prospective] },
      "2030-03-05" => { first_login: [@alpha] },
      "2030-04-30" => { first_login: [third] }
    )

    assert_equal 5, step(funnel, :first_login).typical_wait
    assert_nil step(funnel, :created).typical_wait
    assert_nil step(funnel, :photo_approved).typical_wait
  end

  test "a photo carried over from an earlier year has no wait" do
    funnel = funnel_of(
      SpigotFlowReport::PREVIOUS_YEAR_KEY => { photo_approved: [@alpha] },
      "2030-03-01" => { imported: [@alpha], created: [@alpha], first_login: [@alpha] },
      "2030-03-08" => { online_trained: [@alpha] }
    )

    assert_nil step(funnel, :photo_approved).typical_wait
    assert_nil step(funnel, :online_trained).typical_wait
  end

  test "the worst milestone is the fullest one whose next step is the applicant's own" do
    people = [@prospective, @alpha]
    signed_up = { imported: people, created: people, training_signups: people }
    assert_nil funnel_of("2030-03-01" => signed_up).worst

    stalled = { imported: people, created: people, first_login: [@alpha], photo_approved: [@alpha], dropped: [@alpha] }
    assert_equal :created, funnel_of("2030-03-01" => stalled).worst.stage

    stalled[:first_login] = people
    stalled[:photo_approved] = people
    assert_equal :photo_approved, funnel_of("2030-03-01" => stalled).worst.stage
  end

  private

  def funnel_of(days) = SpigotFlowFunnel.new(days.map { |day, stages| { day:, **stages } })

  def step(funnel, stage) = funnel.steps.find { |step| step.stage == stage }

  def stopped(funnel, stage) = step(funnel, stage).then { |step| [step.waiting, step.dropped] }

  def entry(name) = person(name).then { |person| { id: person.id, callsign: person.callsign } }

  # How the report returns an application that has no account.
  def nameless = { id: "", callsign: "" }
end
