# frozen_string_literal: true

# Dates and attendance-year rules for the volunteer intake cycle.
#
# Every comparison normalizes to Date: Current.today is a DateTime on the
# training server (Groundhog Day), and EventDate.first_monday_of_september
# returns midnight as a Time.
module IntakeCycle
  START = [3, 1].freeze
  LAST_DAY = [7, 1].freeze
  FIRST_EVENT_YEAR = 1986

  # Which intake year an application submitted on date belongs to.
  # After July 1 belongs to next year's cycle; otherwise the date's own year.
  def self.year_for(date = Current.today)
    day = date.to_date
    day > last_day(day.year) ? day.year + 1 : day.year
  end

  # Whether the intake cycle is open on date (March 1 through July 1).
  def self.open?(date = Current.today)
    day = date.to_date
    day.between?(start_day(day.year), last_day(day.year))
  end

  # Whether the "cycle has ended" notice applies on date (July 2 through Labor Day).
  def self.ended_notice?(date = Current.today)
    day = date.to_date
    day > last_day(day.year) && day <= labor_day(day.year)
  end

  # Years an applicant can report having attended: 1986 through last year,
  # plus this year starting the day after Labor Day.
  def self.attended_years(date = Current.today)
    day = date.to_date
    last_year = day > labor_day(day.year) ? day.year : day.year - 1
    (FIRST_EVENT_YEAR..last_year).to_a
  end

  def self.start_day(year)
    Date.new(year, *START)
  end
  private_class_method :start_day

  def self.last_day(year)
    Date.new(year, *LAST_DAY)
  end
  private_class_method :last_day

  def self.labor_day(year)
    EventDate.first_monday_of_september(year).to_date
  end
  private_class_method :labor_day
end
