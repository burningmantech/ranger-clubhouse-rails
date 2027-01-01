# frozen_string_literal: true

class LeadershipMember < ApplicationRecord
  self.table_name = "leadership_member"
  self.audit_model = true

  FIRST_YEAR = 1992
  FIRST_DATE = Date.new(FIRST_YEAR, 1, 1)
  # Tenure counts from here when nobody recorded when the person joined: the
  # first day of the oldest season the leadership spreadsheet covers.
  TENURE_FALLBACK_START = Date.new(2015, 11, 1)

  # A year's event cycle runs November 1 of the year before through October 31.
  def self.cycle_start(year) = Date.new(year - 1, 11, 1)

  def self.cycle_end(year) = Date.new(year, 10, 31)

  ROLE_MEMBER = "member"
  ROLE_OPS_REP = "ops-rep"
  ROLE_EMERITUS = "emeritus"
  ROLE_ADMIN = "admin"

  ROLES = [
    ROLE_MEMBER,
    ROLE_OPS_REP,
    ROLE_EMERITUS,
    ROLE_ADMIN
  ].freeze

  ROLE_LABELS = {
    ROLE_MEMBER => "Member",
    ROLE_OPS_REP => "Ops Rep",
    ROLE_EMERITUS => "Consulting / Emeritus",
    ROLE_ADMIN => "Administrative"
  }.freeze

  FORMER_MEMBER = "Former Member"
  NOTES_LIMIT = 2_000

  belongs_to :person, optional: true
  belongs_to :team, optional: true

  attr_accessor :skip_end_date_cascade

  normalizes :handle, :email, :team_name, :notes, with: ->(value) { value.strip.presence }

  validates :role, inclusion: { in: ROLES, message: "Choose a role from the list." }
  # The column is NOT NULL; a blank value casts to nil and would reach MariaDB
  # as a NotNullViolation instead of redisplaying the form.
  validates :year_round_contributor,
            inclusion: { in: [true, false],
                         message: "Choose Yes or No for 40 hours or more year round contributions." }
  validates :notes, length: { maximum: NOTES_LIMIT }
  validate :year_in_range

  # Guarded on the raw input so an unreadable date (which casts to nil) gets
  # the readability error rather than "can't be blank".
  validates :start_date, presence: true, if: -> { start_date_before_type_cast.blank? }
  validate :start_date_is_readable
  validates_date :start_date,
                 on_or_after: FIRST_DATE,
                 on_or_after_message: "The event cycle start can't be before #{FIRST_YEAR}.",
                 on_or_before: -> { Current.today.to_date },
                 on_or_before_message: "The event cycle start can't be in the future.",
                 if: -> { start_date.present? }
  validate :start_date_not_after_cycle_end

  validate :join_date_is_readable
  validates_date :join_date,
                 on_or_after: FIRST_DATE,
                 on_or_after_message: "The join date can't be before #{FIRST_YEAR}.",
                 on_or_before: -> { Current.today.to_date },
                 on_or_before_message: "The join date can't be in the future.",
                 if: -> { join_date.present? }
  validate :join_date_not_after_start_date

  validate :end_date_is_readable
  validates_date :end_date,
                 on_or_after: FIRST_DATE,
                 on_or_after_message: "The end date can't be before #{FIRST_YEAR}.",
                 on_or_before: -> { Current.today.to_date },
                 on_or_before_message: "The end date can't be in the future.",
                 if: -> { end_date.present? }
  validate :end_date_not_before_start_date

  validate :person_or_handle
  validate :team_or_team_name
  validate :email_valid
  validate :unique_membership

  after_update :close_earlier_open_records

  def self.current_season(date = Current.today.to_date)
    date.month >= 11 ? date.year + 1 : date.year
  end

  def name = person&.callsign || handle

  def ranger? = person_id.present?

  def former? = end_date.present?

  def left_mid_season?
    end_date.present? && year.is_a?(Integer) && end_date < self.class.cycle_end(year)
  end

  def role_label = former? ? FORMER_MEMBER : ROLE_LABELS.fetch(role, role)

  # End of the Event Cycle Days count: the stored end date or today, capped at
  # the event cycle's last day (October 31 of year) for every row. Used only by
  # `days`, never displayed.
  def shown_end_date
    finish = end_date || Current.today.to_date
    year.is_a?(Integer) ? [finish, self.class.cycle_end(year)].min : finish
  end

  def days
    return nil unless start_date

    [(shown_end_date - start_date).to_i, 0].max
  end

  def tenure_estimated? = join_date.blank?

  def tenure_counted_from
    join_date || [start_date, TENURE_FALLBACK_START].compact.min
  end

  # Days from joining to leaving, or to today for a current member. Unlike
  # Event Cycle Days this is NOT capped at the cycle's last day: tenure runs across cycles.
  def tenure_days
    days = (tenure_finish - tenure_counted_from).to_i
    days.negative? ? nil : days
  end

  # [years, months, days] by the calendar, or nil when tenure_days is nil.
  # Whole months are counted first (start >> n clamps a month-end start), the rest is days.
  def tenure_parts
    return nil if tenure_days.nil?

    start = tenure_counted_from
    finish = tenure_finish
    months = ((finish.year * 12) + finish.month) - ((start.year * 12) + start.month)
    months -= 1 if (start >> months) > finish
    [months / 12, months % 12, (finish - (start >> months)).to_i]
  end

  # Short calendar format ("7y 6m 12d"), dropping leading zero units while
  # keeping zero units after a non-zero one; nil when tenure_parts is nil.
  def tenure_text
    parts = tenure_parts
    return nil unless parts

    years, months, days = parts
    if years.positive?
      "#{years}y #{months}m #{days}d"
    elsif months.positive?
      "#{months}m #{days}d"
    else
      "#{days}d"
    end
  end

  def cadre_directory? = team_id.present?

  def team_title = team&.title || team_name

  def years_closed = @years_closed || []

  def years_left_open = @years_left_open || []

  private

  def tenure_finish = end_date || Current.today.to_date

  def year_in_range
    raw = year_before_type_cast
    integer = raw.is_a?(Integer) || raw.to_s.strip.match?(/\A[+-]?\d+\z/)
    max_year = self.class.current_season
    return if integer && year.between?(FIRST_YEAR, max_year)

    errors.add(:year, "The year must be between #{FIRST_YEAR} and #{max_year}.")
  end

  def start_date_is_readable
    return if start_date.present? || start_date_before_type_cast.blank?

    errors.add(:start_date, "The event cycle start is not a date we could read. Pick one from the calendar.")
  end

  def start_date_not_after_cycle_end
    return if start_date.blank? || !year.is_a?(Integer) || errors.include?(:start_date) || errors.include?(:year)
    return unless start_date > self.class.cycle_end(year)

    errors.add(:start_date,
               "The event cycle start must be on or before October 31, #{year}, the last day of the #{year} event cycle.")
  end

  def join_date_is_readable
    return if join_date.present? || join_date_before_type_cast.blank?

    errors.add(:join_date, "The join date is not a date we could read. Pick one from the calendar.")
  end

  def join_date_not_after_start_date
    return if join_date.blank? || start_date.blank? || errors.include?(:join_date) || errors.include?(:start_date)
    return unless join_date > start_date

    errors.add(:join_date, "The join date must be on or before the event cycle start.")
  end

  def end_date_is_readable
    return if end_date.present? || end_date_before_type_cast.blank?

    errors.add(:end_date, "The end date is not a date we could read. Pick one from the calendar.")
  end

  def end_date_not_before_start_date
    return if start_date.blank? || end_date.blank? || errors.include?(:end_date)
    return unless end_date < start_date

    errors.add(:end_date, "The end date must be on or after the event cycle start.")
  end

  def person_or_handle
    if person_id.present? && handle.present?
      errors.add(:handle, "Choose a Ranger or enter a handle, not both.")
    elsif person_id.blank? && handle.blank?
      errors.add(:person_id, "Choose a Ranger or enter a handle.")
    end

    errors.add(:person_id, "The Ranger chosen could not be found.") if person_id.present? && person.nil?
  end

  def team_or_team_name
    if team_id.present? && team_name.present?
      errors.add(:team_name, "Choose a team or enter a team name, not both.")
    elsif team_id.blank? && team_name.blank?
      errors.add(:team_id, "Choose a team or enter a team name.")
    end

    errors.add(:team_id, "The team chosen could not be found.") if team_id.present? && team.nil?
  end

  def email_valid
    return if email.blank?

    if handle.blank? || person_id.present?
      errors.add(:email, "An email address is kept only for someone who is not a Ranger.")
    elsif !email.match?(URI::MailTo::EMAIL_REGEXP)
      errors.add(:email, Person::EMAIL_MESSAGE)
    end
  end

  def unique_membership
    return if year.blank? || (person_id.blank? && handle.blank?) || (team_id.blank? && team_name.blank?)
    return if errors.include?(:year) || errors.include?(:person_id) || errors.include?(:handle) ||
              errors.include?(:team_id) || errors.include?(:team_name) || errors.include?(:end_date)

    scope = self.class.where(year:, person_id:, handle:, team_id:, team_name:, end_date:)
    scope = scope.where.not(id:) if persisted?
    return unless scope.exists?

    message = if end_date.blank?
                "#{name} is already a current member of this team in #{year}."
              else
                "#{name} already has a #{year} record on this team with that end date."
              end
    errors.add(:base, message)
  end

  # When an open record is given an end date, earlier years' open records for
  # the same person and team, as the record read before this save and as it
  # reads now, receive the same end date, each writing its own audit entry
  # without cascading again. An earlier row that starts after the end date is
  # left open (a row cannot end before it starts) so the reader is told and can
  # fix its dates.
  def close_earlier_open_records
    @years_closed = []
    @years_left_open = []
    return if skip_end_date_cascade

    previous_end, current_end = saved_change_to_end_date
    return unless previous_end.nil? && current_end.present?

    earlier_open_records.each do |record|
      if record.start_date > current_end
        @years_left_open << record.year
        next
      end

      record.skip_end_date_cascade = true
      record.audit_user_id = audit_user_id
      record.audit_reason = "End date copied from the #{year} record."
      record.end_date = current_end
      record.save!(validate: false)
      @years_closed << record.year
    end
  end

  # The save that enters the end date can also rename the handle, swap a handle
  # for a Ranger or move the team, so earlier rows are matched on the record as
  # it read before this save and as it reads now.
  def earlier_open_records
    saved = { person_id:, handle:, team_id:, team_name: }
    before = saved.keys.index_with { |name| attribute_before_last_save(name) }

    self.class
        .where(saved).or(self.class.where(before))
        .where(end_date: nil, year: ...year)
        .order(:year, :id)
  end
end
