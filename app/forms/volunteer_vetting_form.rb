# frozen_string_literal: true

# Validates one step at a time of Part 1 (Check You Qualify) of the public
# volunteer application. Answers ride in session[:volunteer]. The years
# question is reused on the applicant's link (/volunteer/:uuid), where
# save_received_years and save_hold_years write the answer to the application.
#
# All cycle dates and qualifying-year rules come exclusively from IntakeCycle,
# ProspectiveApplication.qualifying_years, and EventYearSpan.
class VolunteerVettingForm
  include ActiveModel::Model
  include ActiveModel::Attributes

  REASON_BECOME_RANGER = "become_ranger"
  REASON_TRAINING_ONLY = "training_only"
  REASON_RETURNING_RANGER = "returning_ranger"

  REASON_OPTIONS = [
    ["I want to become a Black Rock Ranger", REASON_BECOME_RANGER],
    ["I only want to attend a Ranger training session", REASON_TRAINING_ONLY],
    ["I am a returning Black Rock Ranger", REASON_RETURNING_RANGER]
  ].freeze

  YES_NO_VALUES = %w[yes no].freeze
  # "never" (has never been to Burning Man) stops the applicant exactly as
  # "no" (not within the qualifying window) does.
  ATTENDED_VALUES = (YES_NO_VALUES + %w[never]).freeze

  attribute :cycle_continue, :string
  attribute :reason, :string
  attribute :over_18, :string
  attribute :attended, :string
  attribute :years, default: -> { [] }
  attribute :year, :integer
  attribute :today, default: -> { Current.today.to_date }

  validates :cycle_continue,
            inclusion: {
              in: YES_NO_VALUES,
              message: ->(form, _) { "Choose whether you want to continue applying for the #{form.intake_year} event." }
            },
            on: :cycle_notice
  validates :reason,
            inclusion: { in: REASON_OPTIONS.map(&:last), message: "Choose why you are applying." },
            on: :reason
  validates :over_18,
            inclusion: {
              in: YES_NO_VALUES,
              message: ->(form, _) { "Choose whether you will be 18 or older by the #{form.intake_year} event." }
            },
            on: :age
  validates :attended,
            inclusion: {
              in: ATTENDED_VALUES,
              message: ->(form, _) { "Choose whether you have attended Burning Man at least once from #{form.qualifying_range_text}." }
            },
            on: :attended
  validate :validate_years, on: :years
  # A qualification hold asks what the applicant attended, whatever the answer:
  # the coordinators judge it, so no qualifying year is demanded.
  validate :validate_offered_years, on: :hold_years

  def years=(values)
    @raw_years = Array(values).map(&:to_s).reject(&:blank?)
    parsed = @raw_years.filter_map { |value| Integer(value, 10) if value.match?(/\A\d+\z/) }.uniq.sort
    super(parsed)
  end

  def intake_year
    @intake_year ||= year || IntakeCycle.year_for(today)
  end

  def cycle_open?
    IntakeCycle.open?(today)
  end

  def ended_notice?
    IntakeCycle.ended_notice?(today)
  end

  def review_start_date
    Date.new(intake_year, *IntakeCycle::START)
  end

  # All years the years page offers: 1986 through last year, plus this year
  # starting the day after Labor Day, never including the intake year itself.
  def offered_years
    @offered_years ||= IntakeCycle.attended_years(today).select { |event_year| event_year < intake_year }
  end

  # Qualifying years for this intake cycle that have already taken place and
  # are offered on the years page. Between July 2 and Labor Day this year's
  # event has not happened yet, so a 2027 application shows 2017 to 2025.
  def offered_qualifying_years
    @offered_qualifying_years ||= ProspectiveApplication.qualifying_years(intake_year) & offered_years
  end

  def qualifying_range_text
    EventYearSpan.in_words(offered_qualifying_years.first, offered_qualifying_years.last)
  end

  def qualifying_range_includes_pandemic_years?
    EventYearSpan.skips_years?(offered_qualifying_years)
  end

  def no_qualifying_years?
    @no_qualifying_years == true
  end

  # Saves the years edited from Application Received without changing status
  # or year. Returns false on validation error, :status_changed if the
  # application left pending/queued before the lock, or :saved when committed.
  def save_received_years(application)
    return false unless valid?(:years)

    ProspectiveApplication.transaction do
      application.lock!
      next :status_changed unless application.status_pending? || application.status_queued?

      application.update!(events_attended: years.join(";"), experience: ProspectiveApplication.experience_for_years(years))
      :saved
    end
  end

  # Saves the years asked for by a qualification hold and moves the status on
  # in one locked transaction. Returns false on validation error,
  # :status_changed if the status moved before the lock, or :saved when committed.
  def save_hold_years(application, expected_status:, next_status:)
    return false unless valid?(:hold_years)

    ProspectiveApplication.transaction do
      application.lock!
      next :status_changed unless application.status == expected_status

      application.update!(
        events_attended: years.join(";"),
        experience: ProspectiveApplication.experience_for_years(years),
        status: next_status
      )
      :saved
    end
  end

  private

  def validate_years
    @no_qualifying_years = false
    return unless validate_offered_years
    return if years.intersect?(offered_qualifying_years)

    @no_qualifying_years = true
    errors.add(:years, "Select at least one Burning Man event you attended from #{qualifying_range_text}.")
  end

  # @return [Boolean] true when every posted year is one the page offers
  def validate_offered_years
    raw = @raw_years || years.map(&:to_s)
    if raw.any? { |value| !value.match?(/\A\d+\z/) }
      errors.add(:years, "Only official Burning Man event years listed on this page can be selected.")
      return false
    end

    if years.any? { |year| !offered_years.include?(year) }
      errors.add(:years, "Only official Burning Man event years listed on this page can be selected.")
      return false
    end

    true
  end
end
