# frozen_string_literal: true

require "test_helper"

class LeadershipMemberTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers

  setup do
    travel_to Time.zone.local(2026, 8, 15, 12, 0, 0)
    Current.reset
    Current.groundhog_day_time = nil
    Current.person = person(:auditor_ranger)
    @ranger = person(:active_ranger)
    @other_ranger = person(:ranger_with_custom_gender)
    @team = teams(:council_cadre)
    @other_team = teams(:mentor_cadre)
  end

  teardown do
    Current.groundhog_day_time = nil
    Current.person = nil
    Current.reset
    travel_back
  end

  test "a year's event cycle runs from november 1 of the year before through october 31" do
    assert_equal Date.new(2025, 11, 1), LeadershipMember.cycle_start(2026)
    assert_equal Date.new(2026, 10, 31), LeadershipMember.cycle_end(2026)
  end

  # ==========================================================================
  # Normalization
  # ==========================================================================

  test "strips surrounding whitespace from handle, email, team name and notes" do
    member = build_member(person: nil, handle: "  Dusty  ", email: "  dusty@example.com  ",
                          team: nil, team_name: "  Special Ops  ", notes: "  Leads logistics  ")

    assert_equal "Dusty", member.handle
    assert_equal "dusty@example.com", member.email
    assert_equal "Special Ops", member.team_name
    assert_equal "Leads logistics", member.notes
  end

  test "turns blank handle, email, team name and notes into nil" do
    member = build_member(handle: "   ", email: "", team_name: "\t\n", notes: "   ")

    assert_nil member.handle
    assert_nil member.email
    assert_nil member.team_name
    assert_nil member.notes
  end

  # ==========================================================================
  # Role validation
  # ==========================================================================

  test "accepts all four leadership roles" do
    LeadershipMember::ROLES.each do |role|
      member = build_member(role:)
      assert member.valid?, "expected role #{role} to be valid: #{member.errors.full_messages.to_sentence}"
    end
  end

  test "rejects a blank or unknown role" do
    [nil, "", "director"].each do |role|
      member = build_member(role:)

      assert_not member.valid?, "#{role.inspect} should be rejected"
      assert_equal ["Choose a role from the list."], member.errors[:role]
    end
  end

  # ==========================================================================
  # Year validation
  # ==========================================================================

  test "accepts 1992 and the current year" do
    assert build_member(year: 1992).valid?
    assert build_member(year: Current.year).valid?
  end

  test "current_season rolls over on November 1 and governs year validation" do
    assert_equal 2026, LeadershipMember.current_season(Date.new(2026, 10, 31))
    assert_equal 2027, LeadershipMember.current_season(Date.new(2026, 11, 1))

    travel_to Time.zone.local(2026, 10, 31, 23, 0, 0) do
      assert_equal 2026, LeadershipMember.current_season
      next_season = build_member(year: 2027)
      assert_not next_season.valid?
      assert_equal ["The year must be between 1992 and 2026."], next_season.errors[:year]
    end

    travel_to Time.zone.local(2026, 11, 1, 9, 0, 0) do
      assert_equal 2027, LeadershipMember.current_season
      assert build_member(year: 2027).valid?

      too_far = build_member(year: 2028)
      assert_not too_far.valid?
      assert_equal ["The year must be between 1992 and 2027."], too_far.errors[:year]
    end
  end

  test "rejects years before 1992, after the current year, blank or non-integer" do
    expected = "The year must be between 1992 and #{Current.year}."

    [1991, Current.year + 1, nil, "", "abc", 2025.5, "2025.5"].each do |year|
      member = build_member(year:)

      assert_not member.valid?, "#{year.inspect} should be rejected"
      assert_equal [expected], member.errors[:year], "for #{year.inspect}"
    end
  end

  # ==========================================================================
  # Date validations
  # ==========================================================================

  test "accepts start date of 1992-01-01 and today" do
    assert build_member(start_date: Date.new(1992, 1, 1)).valid?
    assert build_member(start_date: Current.today.to_date).valid?
  end

  test "each kind of bad start date reports one fitting message" do
    {
      nil => "Event cycle start can't be blank.",
      "" => "Event cycle start can't be blank.",
      "nonsense" => "The event cycle start is not a date we could read. Pick one from the calendar.",
      "2026-13-45" => "The event cycle start is not a date we could read. Pick one from the calendar.",
      Date.new(1991, 12, 31) => "The event cycle start can't be before 1992.",
      Current.today.to_date + 1.day => "The event cycle start can't be in the future."
    }.each do |value, message|
      member = build_member(start_date: value)

      assert_not member.valid?, "#{value.inspect} should be rejected"
      assert_equal [message], member.errors[:start_date], "for #{value.inspect}"
    end
  end

  test "accepts a blank join date, 1992-01-01, and a date on or before event cycle start" do
    assert build_member(join_date: nil).valid?
    assert build_member(join_date: "").valid?
    assert build_member(join_date: Date.new(1992, 1, 1)).valid?
    assert build_member(start_date: Current.today.to_date, join_date: Current.today.to_date).valid?
  end

  test "rejects start_date after October 31 of the row's year and join_date after start_date" do
    after_cycle = build_member(year: 2025, start_date: Date.new(2025, 11, 1))
    assert_not after_cycle.valid?
    assert_equal ["The event cycle start must be on or before October 31, 2025, the last day of the 2025 event cycle."],
                 after_cycle.errors[:start_date]

    on_last_day = build_member(year: 2025, start_date: Date.new(2025, 10, 31))
    assert on_last_day.valid?

    join_after_start = build_member(start_date: Date.new(2026, 1, 1), join_date: Date.new(2026, 6, 1))
    assert_not join_after_start.valid?
    assert_equal ["The join date must be on or before the event cycle start."], join_after_start.errors[:join_date]
  end

  test "each kind of bad join date reports one fitting message" do
    {
      "nonsense" => "The join date is not a date we could read. Pick one from the calendar.",
      "2026-13-45" => "The join date is not a date we could read. Pick one from the calendar.",
      Date.new(1991, 12, 31) => "The join date can't be before 1992.",
      Current.today.to_date + 1.day => "The join date can't be in the future."
    }.each do |value, message|
      member = build_member(join_date: value)

      assert_not member.valid?, "#{value.inspect} should be rejected"
      assert_equal [message], member.errors[:join_date], "for #{value.inspect}"
    end
  end

  test "accepts a blank end date, 1992-01-01, same day as start date and today" do
    assert build_member(end_date: nil).valid?
    assert build_member(end_date: "").valid?
    assert build_member(start_date: Date.new(1992, 1, 1), end_date: Date.new(1992, 1, 1)).valid?
    assert build_member(start_date: Date.new(2026, 3, 1), end_date: Date.new(2026, 3, 1)).valid?
    assert build_member(start_date: Date.new(2026, 3, 1), end_date: Current.today.to_date).valid?
  end

  test "each kind of bad end date reports one fitting message" do
    {
      "nonsense" => "The end date is not a date we could read. Pick one from the calendar.",
      "2026-13-45" => "The end date is not a date we could read. Pick one from the calendar.",
      Date.new(1991, 12, 31) => "The end date can't be before 1992.",
      Current.today.to_date + 1.day => "The end date can't be in the future.",
      Date.new(2026, 2, 28) => "The end date must be on or after the event cycle start."
    }.each do |value, message|
      member = build_member(start_date: Date.new(2026, 3, 1), end_date: value)

      assert_not member.valid?, "#{value.inspect} should be rejected"
      assert_equal [message], member.errors[:end_date], "for #{value.inspect}"
    end
  end

  # ==========================================================================
  # Person or handle, team or team name, email, notes
  # ==========================================================================

  test "accepts either a Ranger or a handle" do
    assert build_member(person: @ranger, handle: nil).valid?
    assert build_member(person: nil, handle: "Outside Lead").valid?
  end

  test "rejects both a Ranger and a handle" do
    member = build_member(person: @ranger, handle: "Outside Lead")

    assert_not member.valid?
    assert_equal ["Choose a Ranger or enter a handle, not both."], member.errors[:handle]
  end

  test "rejects neither a Ranger nor a handle" do
    member = build_member(person: nil, handle: nil)

    assert_not member.valid?
    assert_equal ["Choose a Ranger or enter a handle."], member.errors[:person_id]
  end

  test "rejects a person id that names no row" do
    member = build_member(person: nil, person_id: 999_999_999, handle: nil)

    assert_not member.valid?
    assert_equal ["The Ranger chosen could not be found."], member.errors[:person_id]
  end

  test "accepts either a Clubhouse team or a team name" do
    assert build_member(team: @team, team_name: nil).valid?
    assert build_member(team: nil, team_name: "Historic Cadre").valid?
  end

  test "rejects both a team and a team name" do
    member = build_member(team: @team, team_name: "Historic Cadre")

    assert_not member.valid?
    assert_equal ["Choose a team or enter a team name, not both."], member.errors[:team_name]
  end

  test "rejects neither a team nor a team name" do
    member = build_member(team: nil, team_name: nil)

    assert_not member.valid?
    assert_equal ["Choose a team or enter a team name."], member.errors[:team_id]
  end

  test "rejects a team id that names no row" do
    member = build_member(team: nil, team_id: 999_999_999, team_name: nil)

    assert_not member.valid?
    assert_equal ["The team chosen could not be found."], member.errors[:team_id]
  end

  test "accepts a valid email with a handle" do
    member = build_member(person: nil, handle: "Outside Lead", email: "outside@example.com")

    assert member.valid?
  end

  test "rejects an email when a Ranger is chosen" do
    member = build_member(person: @ranger, email: "ranger@example.com")

    assert_not member.valid?
    assert_equal ["An email address is kept only for someone who is not a Ranger."], member.errors[:email]
  end

  test "rejects an email when neither Ranger nor handle is given" do
    member = build_member(person: nil, handle: nil, email: "nobody@example.com")

    assert_not member.valid?
    assert_equal ["An email address is kept only for someone who is not a Ranger."], member.errors[:email]
  end

  test "rejects an invalid email address for a handle" do
    member = build_member(person: nil, handle: "Outside Lead", email: "not-an-email")

    assert_not member.valid?
    assert_equal [I18n.t("errors.messages.email_invalid", attribute: "Email")], member.errors[:email]
  end

  test "limits notes to 2000 characters" do
    assert build_member(notes: "a" * LeadershipMember::NOTES_LIMIT).valid?

    member = build_member(notes: "a" * (LeadershipMember::NOTES_LIMIT + 1))
    assert_not member.valid?
    assert_equal ["Notes is too long (maximum is 2000 characters)."], member.errors[:notes]
  end

  test "requires year_round_contributor to be true or false" do
    expected = "Choose Yes or No for 40 hours or more year round contributions."

    [nil, ""].each do |value|
      member = build_member(year_round_contributor: value)
      assert_not member.valid?, "#{value.inspect} should be rejected"
      assert_equal [expected], member.errors[:year_round_contributor]
    end

    assert build_member(year_round_contributor: "true").valid?
    assert build_member(year_round_contributor: "false").valid?

    default_member = LeadershipMember.new(
      person: @ranger, team: @team, year: 2026,
      role: LeadershipMember::ROLE_MEMBER, start_date: Date.new(2026, 1, 1)
    )
    assert default_member.valid?, default_member.errors.full_messages.to_sentence
  end

  # ==========================================================================
  # Uniqueness
  # ==========================================================================

  test "refuses two open rows for the same person, team and year" do
    create_member!

    duplicate = build_member(start_date: Date.new(2026, 4, 1))
    assert_not duplicate.valid?
    assert_equal ["#{@ranger.callsign} is already a current member of this team in 2026."], duplicate.errors[:base]
  end

  test "refuses two rows with the same person, team, year and end date" do
    end_date = Date.new(2026, 6, 1)
    create_member!(end_date:)

    duplicate = build_member(start_date: Date.new(2026, 4, 1), end_date:)
    assert_not duplicate.valid?
    assert_equal ["#{@ranger.callsign} already has a 2026 record on this team with that end date."],
                 duplicate.errors[:base]
  end

  test "accepts leaving a team and coming back in the same year" do
    create_member!(start_date: Date.new(2026, 1, 1), end_date: Date.new(2026, 4, 1))

    rejoined = build_member(start_date: Date.new(2026, 6, 1), end_date: nil)
    assert rejoined.valid?, rejoined.errors.full_messages.to_sentence
  end

  test "accepts updating an existing row without conflicting with itself" do
    member = create_member!
    member.notes = "Updated notes"

    assert member.valid?, member.errors.full_messages.to_sentence
  end

  test "accepts the same person on a different team or in a different year" do
    create_member!

    assert build_member(team: @other_team).valid?
    assert build_member(year: 2025).valid?
  end

  test "refuses a handle differing only in letter case for the same team and year" do
    create_member!(person: nil, handle: "Dusty", team: nil, team_name: "Historic Cadre")

    duplicate = build_member(person: nil, handle: "dusty", team: nil, team_name: "historic cadre")
    assert_not duplicate.valid?
    assert_equal ["dusty is already a current member of this team in 2026."], duplicate.errors[:base]
  end

  # ==========================================================================
  # Derived readers
  # ==========================================================================

  test "name, ranger?, former?, cadre_directory? and team_title reflect the row" do
    ranger_row = build_member(person: @ranger, team: @team, end_date: nil)
    assert_equal @ranger.callsign, ranger_row.name
    assert ranger_row.ranger?
    assert_not ranger_row.former?
    assert ranger_row.cadre_directory?
    assert_equal @team.title, ranger_row.team_title

    handle_row = build_member(person: nil, handle: "Outside Lead", team: nil, team_name: "Legacy Ops",
                              end_date: Date.new(2026, 5, 1))
    assert_equal "Outside Lead", handle_row.name
    assert_not handle_row.ranger?
    assert handle_row.former?
    assert_not handle_row.cadre_directory?
    assert_equal "Legacy Ops", handle_row.team_title
  end

  test "role_label names each role when open and Former Member when an end date is set" do
    {
      LeadershipMember::ROLE_MEMBER => "Member",
      LeadershipMember::ROLE_OPS_REP => "Ops Rep",
      LeadershipMember::ROLE_EMERITUS => "Consulting / Emeritus",
      LeadershipMember::ROLE_ADMIN => "Administrative"
    }.each do |role, label|
      assert_equal label, build_member(role:, end_date: nil).role_label
      assert_equal LeadershipMember::FORMER_MEMBER,
                   build_member(role:, end_date: Date.new(2026, 5, 1)).role_label
    end
  end

  test "days and shown_end_date count to today for an open row and to end_date for a closed row" do
    open_row = build_member(start_date: Date.new(2026, 8, 1), end_date: nil)
    assert_equal Date.new(2026, 8, 15), open_row.shown_end_date
    assert_instance_of Date, open_row.shown_end_date
    assert_equal 14, open_row.days

    closed_row = build_member(start_date: Date.new(2026, 8, 1), end_date: Date.new(2026, 8, 11))
    assert_equal Date.new(2026, 8, 11), closed_row.shown_end_date
    assert_equal 10, closed_row.days
  end

  test "shown_end_date caps open prior-season rows at October 31 of their year and falls back to today for nil year" do
    travel_to Time.zone.local(2026, 12, 14, 12, 0, 0) do
      prior_open = build_member(year: 2026, start_date: Date.new(2025, 11, 1), end_date: nil)
      assert_equal Date.new(2026, 10, 31), prior_open.shown_end_date
      assert_equal 364, prior_open.days

      current_open = build_member(year: 2027, start_date: Date.new(2026, 11, 1), end_date: nil)
      assert_equal Date.new(2026, 12, 14), current_open.shown_end_date
      assert_equal 43, current_open.days

      prior_closed = build_member(year: 2026, start_date: Date.new(2025, 11, 1), end_date: Date.new(2026, 5, 1))
      assert_equal Date.new(2026, 5, 1), prior_closed.shown_end_date

      # A stored end_date in a later cycle is also capped at October 31 for days.
      ended_later_cycle = build_member(year: 2025, start_date: Date.new(2024, 11, 1), end_date: Date.new(2026, 12, 1))
      assert_equal Date.new(2025, 10, 31), ended_later_cycle.shown_end_date
      assert_equal 364, ended_later_cycle.days

      # A stored row whose start_date is after October 31 of its year floors days at 0.
      negative_days = build_member(year: 2025, start_date: Date.new(2025, 12, 1), end_date: nil)
      assert_equal 0, negative_days.days

      nil_year = build_member(year: nil, start_date: Date.new(2026, 12, 1), end_date: nil)
      assert_equal Date.new(2026, 12, 14), nil_year.shown_end_date
    end
  end

  test "shown_end_date returns a Date even under Groundhog Day time" do
    Current.groundhog_day_time = Time.zone.local(2026, 8, 25, 16, 45, 0)
    open_row = build_member(start_date: Date.new(2026, 8, 20), end_date: nil)

    assert_equal Date.new(2026, 8, 25), open_row.shown_end_date
    assert_instance_of Date, open_row.shown_end_date
    assert_equal 5, open_row.days
  end

  test "tenure_days counts from join_date or fallback without capping at season end, and returns nil when negative" do
    travel_to Time.zone.local(2026, 12, 14, 12, 0, 0) do
      known_closed = build_member(
        year: 2026, join_date: Date.new(2020, 1, 1),
        start_date: Date.new(2025, 11, 1), end_date: Date.new(2026, 1, 1)
      )
      assert_not known_closed.tenure_estimated?
      assert_equal (Date.new(2026, 1, 1) - Date.new(2020, 1, 1)).to_i, known_closed.tenure_days

      # Prior-season open row counts to today, not capped at October 31.
      prior_open = build_member(
        year: 2026, join_date: Date.new(2025, 11, 1),
        start_date: Date.new(2025, 11, 1), end_date: nil
      )
      assert_not prior_open.tenure_estimated?
      assert_equal (Date.new(2026, 12, 14) - Date.new(2025, 11, 1)).to_i, prior_open.tenure_days

      estimated = build_member(
        year: 2026, join_date: nil,
        start_date: Date.new(2025, 11, 1), end_date: nil
      )
      assert estimated.tenure_estimated?
      assert_equal (Date.new(2026, 12, 14) - LeadershipMember::TENURE_FALLBACK_START).to_i, estimated.tenure_days

      # Estimated row with start_date earlier than TENURE_FALLBACK_START counts from start_date.
      early_start = build_member(
        year: 2010, join_date: nil,
        start_date: Date.new(2009, 11, 1), end_date: Date.new(2010, 10, 31)
      )
      assert early_start.tenure_estimated?
      assert_equal Date.new(2009, 11, 1), early_start.tenure_counted_from
      assert_equal 364, early_start.tenure_days

      # Negative tenure (ended before TENURE_FALLBACK_START with no join_date or start_date) is nil.
      historic_ended = build_member(
        year: 2010, join_date: nil,
        start_date: nil, end_date: Date.new(2010, 10, 31)
      )
      assert historic_ended.tenure_estimated?
      assert_nil historic_ended.tenure_days
    end
  end

  test "tenure_parts and tenure_text break down years, months and days across calendar edge cases" do
    travel_to Time.zone.local(2026, 8, 15, 12, 0, 0) do
      # Several years, months and days.
      multi = build_member(join_date: Date.new(2019, 2, 3), end_date: Date.new(2026, 8, 15))
      assert_equal [7, 6, 12], multi.tenure_parts
      assert_equal "7y 6m 12d", multi.tenure_text

      # Under a month drops leading year and month units.
      short = build_member(join_date: Date.new(2026, 8, 3), end_date: Date.new(2026, 8, 15))
      assert_equal [0, 0, 12], short.tenure_parts
      assert_equal "12d", short.tenure_text

      # Under a year drops leading year unit.
      months_only = build_member(join_date: Date.new(2026, 2, 3), end_date: Date.new(2026, 8, 15))
      assert_equal [0, 6, 12], months_only.tenure_parts
      assert_equal "6m 12d", months_only.tenure_text

      # Exactly N years keeps trailing zero months and days.
      exact_years = build_member(join_date: Date.new(2019, 8, 15), end_date: Date.new(2026, 8, 15))
      assert_equal [7, 0, 0], exact_years.tenure_parts
      assert_equal "7y 0m 0d", exact_years.tenure_text

      # Zero months after non-zero years stays.
      zero_months = build_member(join_date: Date.new(2019, 8, 3), end_date: Date.new(2026, 8, 15))
      assert_equal [7, 0, 12], zero_months.tenure_parts
      assert_equal "7y 0m 12d", zero_months.tenure_text

      # Same day is 0d.
      same_day = build_member(join_date: Date.new(2026, 8, 15), end_date: Date.new(2026, 8, 15))
      assert_equal [0, 0, 0], same_day.tenure_parts
      assert_equal "0d", same_day.tenure_text

      # Month-end start (Jan 31 -> Feb 28 of a later non-leap year) clamps via >>.
      month_end = build_member(join_date: Date.new(2025, 1, 31), end_date: Date.new(2026, 2, 28))
      assert_equal [1, 1, 0], month_end.tenure_parts
      assert_equal "1y 1m 0d", month_end.tenure_text

      # Leap-day start (Feb 29 -> Feb 28 and Mar 1 of the next year).
      leap_exact = build_member(join_date: Date.new(2024, 2, 29), end_date: Date.new(2025, 2, 28))
      assert_equal [1, 0, 0], leap_exact.tenure_parts
      assert_equal "1y 0m 0d", leap_exact.tenure_text

      leap_plus_one = build_member(join_date: Date.new(2024, 2, 29), end_date: Date.new(2025, 3, 1))
      assert_equal [1, 0, 1], leap_plus_one.tenure_parts
      assert_equal "1y 0m 1d", leap_plus_one.tenure_text

      # Estimated row from TENURE_FALLBACK_START (2015-11-01 -> 2026-08-15).
      estimated = build_member(join_date: nil, end_date: nil)
      assert_equal [10, 9, 14], estimated.tenure_parts
      assert_equal "10y 9m 14d", estimated.tenure_text

      # Negative tenure (ended before 2015-11-01 with no join_date or start_date) is nil.
      historic = build_member(year: 2010, join_date: nil, start_date: nil, end_date: Date.new(2010, 10, 31))
      assert_nil historic.tenure_parts
      assert_nil historic.tenure_text
    end
  end

  test "left_mid_season? is true only when end_date precedes October 31 of an Integer year" do
    assert_not build_member(year: 2026, end_date: nil).left_mid_season?
    assert build_member(year: 2026, end_date: Date.new(2026, 6, 14)).left_mid_season?
    assert build_member(year: 2026, end_date: Date.new(2026, 10, 30)).left_mid_season?
    assert_not build_member(year: 2025, start_date: Date.new(2024, 11, 1), end_date: Date.new(2025, 10, 31)).left_mid_season?
    assert_not build_member(year: nil, end_date: Date.new(2026, 6, 14)).left_mid_season?
  end

  # ==========================================================================
  # End-date rule
  # ==========================================================================

  test "setting an end date closes open earlier years in order, audits each, and does not cascade again" do
    # Created out of year order so the test proves ordering by year rather than id.
    y2025 = create_member!(year: 2025, start_date: Date.new(2023, 1, 1))
    y2023 = create_member!(year: 2023, start_date: Date.new(2023, 1, 1))
    y2026 = create_member!(year: 2026, start_date: Date.new(2023, 1, 1))
    ActionLog.delete_all

    actor = person(:echelon_ranger)
    closed_on = Date.new(2026, 7, 1)
    y2026.audit_user_id = actor.id
    y2026.update!(end_date: closed_on)

    assert_equal closed_on, y2023.reload.end_date
    assert_equal closed_on, y2025.reload.end_date
    assert_equal [2023, 2025], y2026.years_closed

    # One audit row for the triggering update plus one per closed earlier row;
    # no fourth row means neither closed row cascaded again.
    logs = ActionLog.where(event: "leadership-member-update").order(:id).to_a
    assert_equal 3, logs.size

    cascade_logs = logs.last(2)
    assert_equal [y2023.id, y2025.id], cascade_logs.map { |log| log.data["id"] }
    cascade_logs.each do |log|
      assert_equal "End date copied from the 2026 record.", log.message
      assert_equal actor.id, log.person_id
      assert_equal @ranger.id, log.target_person_id
      assert_equal [nil, closed_on.to_s], log.data["end_date"]
    end
  end

  test "setting an end date closes earlier open rows for a handle and typed team name" do
    y2024 = create_member!(person: nil, handle: "Dusty", team: nil, team_name: "Historic Cadre",
                           year: 2024, start_date: Date.new(2024, 1, 1))
    y2026 = create_member!(person: nil, handle: "Dusty", team: nil, team_name: "Historic Cadre",
                           year: 2026, start_date: Date.new(2024, 1, 1))

    closed_on = Date.new(2026, 7, 1)
    y2026.update!(end_date: closed_on)

    assert_equal closed_on, y2024.reload.end_date
    assert_equal [2024], y2026.years_closed
  end

  test "setting an end date leaves other teams, other people, same year, later years and closed rows alone" do
    already_closed = create_member!(year: 2023, start_date: Date.new(2023, 1, 1), end_date: Date.new(2023, 9, 1))
    other_team_row = create_member!(year: 2024, team: @other_team, start_date: Date.new(2024, 1, 1))
    other_person_row = create_member!(year: 2024, person: @other_ranger, start_date: Date.new(2024, 1, 1))
    same_year_closed = create_member!(year: 2025, start_date: Date.new(2025, 1, 1), end_date: Date.new(2025, 2, 1))
    later_year_row = create_member!(year: 2026, start_date: Date.new(2025, 1, 1))
    target = create_member!(year: 2025, start_date: Date.new(2025, 3, 1))

    target.update!(end_date: Date.new(2025, 8, 1))

    assert_equal Date.new(2023, 9, 1), already_closed.reload.end_date
    assert_nil other_team_row.reload.end_date
    assert_nil other_person_row.reload.end_date
    assert_equal Date.new(2025, 2, 1), same_year_closed.reload.end_date
    assert_nil later_year_row.reload.end_date
    assert_equal [], target.years_closed
  end

  test "setting an end date still closes an earlier row that would not pass validation" do
    y2024 = create_member!(year: 2024, start_date: Date.new(2024, 1, 1))
    y2024.update_columns(notes: "x" * (LeadershipMember::NOTES_LIMIT + 10))
    y2026 = create_member!(year: 2026, start_date: Date.new(2024, 1, 1))

    closed_on = Date.new(2026, 7, 1)
    y2026.update!(end_date: closed_on)

    assert_equal closed_on, y2024.reload.end_date
    assert_equal [2024], y2026.years_closed
  end

  test "creating a row with an end date does not close earlier years" do
    y2024 = create_member!(year: 2024, start_date: Date.new(2024, 1, 1))
    y2026 = create_member!(year: 2026, start_date: Date.new(2024, 1, 1), end_date: Date.new(2026, 7, 1))

    assert_nil y2024.reload.end_date
    assert_equal [], y2026.years_closed
  end

  test "clearing or changing an existing end date does not close earlier years and resets years_closed" do
    y2024 = create_member!(year: 2024, start_date: Date.new(2024, 1, 1))
    y2026 = create_member!(year: 2026, start_date: Date.new(2024, 1, 1))

    y2026.update!(end_date: Date.new(2026, 6, 1))
    assert_equal [2024], y2026.years_closed

    # Reopen 2024 to prove subsequent end-date edits on 2026 do not cascade.
    y2024.update_columns(end_date: nil)

    y2026.update!(end_date: Date.new(2026, 7, 1))
    assert_nil y2024.reload.end_date
    assert_equal [], y2026.years_closed

    y2026.update!(end_date: nil)
    assert_nil y2024.reload.end_date
    assert_equal [], y2026.years_closed
  end

  test "setting an end date leaves earlier rows starting after it open and closes rows starting on it" do
    starts_on_end = create_member!(year: 2024, start_date: Date.new(2024, 6, 1))
    starts_after_end = create_member!(year: 2025, start_date: Date.new(2025, 5, 1))
    y2026 = create_member!(year: 2026, start_date: Date.new(2024, 1, 1))
    ActionLog.delete_all

    closed_on = Date.new(2024, 6, 1)
    y2026.update!(end_date: closed_on)

    assert_equal closed_on, starts_on_end.reload.end_date
    assert_nil starts_after_end.reload.end_date
    assert_equal [2024], y2026.years_closed
    assert_equal [2025], y2026.years_left_open

    logged_ids = ActionLog.where(event: "leadership-member-update").map { |log| log.data["id"] }
    assert_includes logged_ids, starts_on_end.id
    assert_not_includes logged_ids, starts_after_end.id

    y2026.update!(notes: "No end-date change")
    assert_equal [], y2026.years_left_open
  end

  test "setting an end date while renaming the handle and moving the team closes earlier rows under the old values and the new, never a mix" do
    old_row = create_member!(person: nil, handle: "Dusty", team: nil, team_name: "Old Crew",
                             year: 2024, start_date: Date.new(2024, 1, 1))
    new_row = create_member!(person: nil, handle: "Sandy", team: nil, team_name: "New Crew",
                             year: 2025, start_date: Date.new(2025, 1, 1))
    mixed_one = create_member!(person: nil, handle: "Dusty", team: nil, team_name: "New Crew",
                               year: 2025, start_date: Date.new(2025, 1, 1))
    mixed_two = create_member!(person: nil, handle: "Sandy", team: nil, team_name: "Old Crew",
                               year: 2025, start_date: Date.new(2025, 1, 1))
    y2026 = create_member!(person: nil, handle: "Dusty", team: nil, team_name: "Old Crew",
                           year: 2026, start_date: Date.new(2024, 1, 1))

    closed_on = Date.new(2026, 7, 1)
    y2026.update!(handle: "Sandy", team_name: "New Crew", end_date: closed_on)

    assert_equal closed_on, old_row.reload.end_date
    assert_equal closed_on, new_row.reload.end_date
    assert_nil mixed_one.reload.end_date
    assert_nil mixed_two.reload.end_date
    assert_equal [2024, 2025], y2026.years_closed
  end

  test "setting an end date while swapping a handle for a Ranger closes earlier rows under both" do
    handle_row = create_member!(person: nil, handle: "Dusty", team: @team,
                                year: 2024, start_date: Date.new(2024, 1, 1))
    ranger_row = create_member!(person: @ranger, handle: nil, team: @team,
                                year: 2025, start_date: Date.new(2025, 1, 1))
    other_row = create_member!(person: @other_ranger, handle: nil, team: @team,
                               year: 2025, start_date: Date.new(2025, 1, 1))
    y2026 = create_member!(person: nil, handle: "Dusty", team: @team,
                           year: 2026, start_date: Date.new(2024, 1, 1))

    closed_on = Date.new(2026, 7, 1)
    y2026.update!(person: @ranger, handle: nil, end_date: closed_on)

    assert_equal closed_on, handle_row.reload.end_date
    assert_equal closed_on, ranger_row.reload.end_date
    assert_nil other_row.reload.end_date
  end

  private

  def build_member(**attrs)
    year = attrs.fetch(:year, 2026)
    default_start = if year.is_a?(Integer)
                      [Date.new(year - 1, 11, 1), LeadershipMember::FIRST_DATE].max
                    else
                      Date.new(2026, 1, 1)
                    end
    defaults = {
      person: @ranger,
      team: @team,
      year:,
      role: LeadershipMember::ROLE_MEMBER,
      start_date: default_start,
      end_date: nil,
      year_round_contributor: false
    }
    LeadershipMember.new(defaults.merge(attrs))
  end

  def create_member!(**attrs)
    build_member(**attrs).tap(&:save!)
  end
end
