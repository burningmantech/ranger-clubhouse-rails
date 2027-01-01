# frozen_string_literal: true

require "test_helper"

class VolunteerVettingFormTest < ActiveSupport::TestCase
  test "in August 2026, a 2027 application shows 2017 to 2025 and offers 1986 through 2025" do
    form = VolunteerVettingForm.new(today: Date.new(2026, 8, 15))

    assert_equal 2027, form.intake_year
    assert_not form.cycle_open?
    assert form.ended_notice?
    assert_equal "2017 to 2025", form.qualifying_range_text
    assert form.qualifying_range_includes_pandemic_years?
    assert_equal (1986..2025).to_a, form.offered_years
  end

  test "on the day after Labor Day 2026, this year joins the offered years and qualifying range" do
    form = VolunteerVettingForm.new(today: Date.new(2026, 9, 8))

    assert_equal 2027, form.intake_year
    assert_not form.ended_notice?
    assert_equal "2017 to 2026", form.qualifying_range_text
    assert_equal (1986..2026).to_a, form.offered_years
  end

  test "when the qualifying range no longer spans 2020 and 2021, pandemic years are not reported in the range" do
    form = VolunteerVettingForm.new(today: Date.new(2032, 5, 15))

    assert_equal "2022 to 2031", form.qualifying_range_text
    assert_not form.qualifying_range_includes_pandemic_years?
  end

  test "2020 and 2021 can be selected but never count as a qualifying year" do
    with_qualifying = VolunteerVettingForm.new(today: Date.new(2026, 8, 15), years: %w[2020 2025])
    assert with_qualifying.valid?(:years)
    assert_equal [2020, 2025], with_qualifying.years

    alone = VolunteerVettingForm.new(today: Date.new(2026, 8, 15), years: %w[2020 2021])
    assert_not alone.valid?(:years)
    assert alone.no_qualifying_years?
  end

  test "years validation flags missing qualifying years with the offered range" do
    form = VolunteerVettingForm.new(today: Date.new(2026, 8, 15), years: ["2015"])

    assert_not form.valid?(:years)
    assert form.no_qualifying_years?
    assert_match(/2017 to 2025/, form.errors[:years].join(" "))
  end

  test "years validation refuses a year not yet offered before the day after Labor Day" do
    form = VolunteerVettingForm.new(today: Date.new(2026, 9, 7), years: ["2026"])

    assert_not form.valid?(:years)
    assert_not form.no_qualifying_years?
  end

  test "an explicit application year scopes qualifying and offered years to that intake year" do
    form = VolunteerVettingForm.new(today: Date.new(2026, 12, 18), year: 2026, years: ["2016"])

    assert_equal 2026, form.intake_year
    assert_equal (1986..2025).to_a, form.offered_years
    assert_equal "2016 to 2025", form.qualifying_range_text
    assert form.valid?(:years)

    future_for_application = VolunteerVettingForm.new(today: Date.new(2026, 12, 18), year: 2026, years: ["2026"])
    assert_not future_for_application.valid?(:years)
  end

  test "save_received_years saves years and experience while pending, and refuses bad years or a moved status" do
    application = years_application(ProspectiveApplication::STATUS_PENDING)

    assert_equal false, years_form(%w[1985]).save_received_years(application)
    assert_equal "2024", application.reload.events_attended

    assert_equal :saved, years_form(%w[2024 2019]).save_received_years(application)
    application.reload
    assert_equal "2019;2024", application.events_attended
    assert_equal ProspectiveApplication::EXPERIENCE_BRC2, application.experience
    assert_equal ProspectiveApplication::STATUS_PENDING, application.status

    application.update_column(:status, ProspectiveApplication::STATUS_APPROVED)
    assert_equal :status_changed, years_form(%w[2022]).save_received_years(application)
    assert_equal "2019;2024", application.reload.events_attended
  end

  test "save_hold_years saves years and the next status, and writes nothing once the status moved" do
    application = years_application(ProspectiveApplication::STATUS_HOLD_QUALIFICATION_ISSUE)
    hold = { expected_status: ProspectiveApplication::STATUS_HOLD_QUALIFICATION_ISSUE,
             next_status: ProspectiveApplication::STATUS_PENDING }

    assert_equal false, years_form(%w[abc]).save_hold_years(application, **hold)

    application.update_column(:status, ProspectiveApplication::STATUS_HOLD_PII_ISSUE)
    assert_equal :status_changed, years_form(%w[2019]).save_hold_years(application, **hold)
    assert_equal "2024", application.reload.events_attended

    application.update_column(:status, ProspectiveApplication::STATUS_HOLD_QUALIFICATION_ISSUE)
    assert_equal :saved, years_form(%w[2019]).save_hold_years(application, **hold)
    application.reload
    assert_equal "2019", application.events_attended
    assert_equal ProspectiveApplication::EXPERIENCE_BRC1, application.experience
    assert_equal ProspectiveApplication::STATUS_PENDING, application.status
  end

  private

  def years_application(status)
    ProspectiveApplication.create!(email: "years.#{status}@example.com", year: 2026, status:, events_attended: "2024",
                                   experience: ProspectiveApplication::EXPERIENCE_BRC1)
  end

  def years_form(years)
    VolunteerVettingForm.new(today: Date.new(2026, 5, 15), year: 2026, years:)
  end
end
