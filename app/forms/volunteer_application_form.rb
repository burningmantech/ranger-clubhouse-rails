# frozen_string_literal: true

# Validates and cleans one question at a time of Part 3 (Your Application) of
# the public volunteer application. Structured around per-question validation
# contexts so hold-resolution pages can reuse the same rules for a single
# question.
class VolunteerApplicationForm
  include ActiveModel::Model
  include ActiveModel::Attributes

  HANDLE_COUNT = 5
  HANDLE_ATTRIBUTES = (1..HANDLE_COUNT).map { |index| :"handle_#{index}" }.freeze
  CONTACT_ATTRIBUTES = %i[
    first_name last_name street city state postal_code country phone
  ].freeze
  WHY_MIN_LENGTH = 20
  WHY_MAX_BYTES = 65_535
  HANDLE_MIN_ALNUM = 4
  HANDLE_MAX_LENGTH = Person::CALLSIGN_MAX_LENGTH
  KNOWN_PEOPLE_MAX_LENGTH = 255
  FIRST_NAME_MAX_LENGTH = 50
  LAST_NAME_MAX_LENGTH = 50
  STREET_MAX_LENGTH = 128
  CITY_MAX_LENGTH = 50
  POSTAL_CODE_MAX_LENGTH = 10
  COUNTRY_MAX_LENGTH = 25
  PHONE_MIN_LENGTH = 9
  PHONE_MAX_LENGTH = 25
  PHONE_INVALID_MESSAGE = "Phone must be only a phone number, with its country code, like +1 775 555 0199."
  RANGER_WORD_PATTERN = /\branger\b/i

  VALID_COUNTRY_CODES = CountryStateHelper::COUNTRY_OPTIONS.filter_map { |_, code| code.presence }.freeze
  VALID_STATES_BY_COUNTRY = CountryStateHelper::STATES_BY_COUNTRY
                              .transform_keys(&:to_s)
                              .transform_values { |pairs| pairs.map(&:last).freeze }
                              .freeze
  STATE_PROMPTS = {
    "US" => ["state", "the United States"],
    "CA" => ["province", "Canada"],
    "AU" => ["state or territory", "Australia"]
  }.freeze

  # All Part 3 steps in the order the application asks them.
  # Matches ProspectiveQuestionnaire::QUESTIONS.
  STEPS = %w[why_volunteer handles known_rangers known_applicants contact_details].freeze

  # Part 3 steps that accept PATCH saves through this form object.
  EDITABLE_STEPS = STEPS

  # Answers editable from Application Received while status is pending or queued.
  RECEIVED_EDITABLE_STEPS = (%w[events_attended] + STEPS).freeze

  attribute :why_volunteer, :string
  HANDLE_ATTRIBUTES.each { |attr| attribute attr, :string }
  attribute :known_rangers, :string
  attribute :known_applicants, :string
  CONTACT_ATTRIBUTES.each { |attr| attribute attr, :string }

  attr_writer :rejected_handles

  validate :validate_why_volunteer, on: :why_volunteer
  validate :validate_handles, on: :handles
  validate :validate_known_rangers, on: :known_rangers
  validate :validate_known_applicants, on: :known_applicants
  validate :validate_contact_details, on: :contact_details

  class << self
    def from_application(application)
      handles = application.handle_list
      attrs = {
        why_volunteer: application.why_volunteer.to_s,
        known_rangers: application.known_rangers.to_s,
        known_applicants: application.known_applicants.to_s,
        first_name: application.first_name.to_s,
        last_name: application.last_name.to_s,
        street: application.street.to_s,
        city: application.city.to_s,
        state: application.state.to_s,
        postal_code: application.postal_code.to_s,
        country: application.country.to_s,
        phone: application.phone.to_s
      }
      HANDLE_ATTRIBUTES.each_with_index do |attr, index|
        attrs[attr] = handles[index].to_s
      end
      new(attrs)
    end

    # Builds a blank five-handle form for a more-handles hold page, always
    # starting with five empty boxes regardless of any handles currently stored,
    # carrying the application's previously turned-down handles for validation.
    def for_more_handles(application)
      new(rejected_handles: application.rejected_handle_list)
    end

    # The step to open when the applicant returns to /volunteer/:uuid without
    # an explicit ?step=. Derived strictly from saved columns (no session state
    # and no separate progress column): the first unanswered required step, else
    # the step after the last answered optional step.
    def resume_step_for(application)
      return "why_volunteer" if application.why_volunteer.blank?
      return "handles" if application.handles.blank?
      return "contact_details" if application.known_applicants.present?
      return "known_rangers" if application.known_rangers.blank?

      "known_applicants"
    end

    # Ensures an applicant cannot skip past an unanswered required question via
    # ?step=, while still allowing movement across optional questions even when
    # left blank.
    def missing_prerequisite_for(application, step)
      return nil if step == "why_volunteer"
      return "why_volunteer" if application.why_volunteer.blank?
      return nil if step == "handles"
      return "handles" if application.handles.blank?

      nil
    end

    def step_number(step)
      index = STEPS.index(step.to_s)
      index + 1 if index
    end

    def next_step_after(step)
      index = STEPS.index(step.to_s)
      STEPS[index + 1] if index
    end

    def previous_step_before(step)
      index = STEPS.index(step.to_s)
      STEPS[index - 1] if index&.positive?
    end

    # Collapses runs of horizontal whitespace and blank lines while keeping
    # intentional line breaks between non-empty lines.
    def clean_why_volunteer(value)
      value.to_s
           .gsub("\r\n", "\n")
           .tr("\r", "\n")
           .split("\n")
           .map { |line| line.gsub(/[^\S\n]+/, " ").strip }
           .reject(&:empty?)
           .join("\n")
    end

    # Keeps letters, numbers, spaces, and any hyphen, apostrophe, or period
    # inside a handle; removes all other punctuation and leading/trailing marks.
    def clean_handle(value)
      value.to_s
           .tr("\u2018\u2019", "'")
           .gsub(/[^\p{L}\p{N}\s\-'.]/, "")
           .gsub(/\s+/, " ")
           .strip
           .gsub(/\A[\-'.\s]+|[\-'.\s]+\z/, "")
    end

    # Collapses whitespace and repeated punctuation runs. Blank input always
    # becomes an empty string, never nil.
    def clean_optional_list(value)
      value.to_s
           .gsub(/\s+/, " ")
           .gsub(/(\p{P})\1+/, "\\1")
           .strip
    end

    # Collapses runs of whitespace into single spaces for single-line fields.
    def clean_single_line(value)
      value.to_s.gsub(/\s+/, " ").strip
    end
  end

  def rejected_handles
    @rejected_handles || []
  end

  def cleaned_why_volunteer
    self.class.clean_why_volunteer(why_volunteer)
  end

  def cleaned_handles
    HANDLE_ATTRIBUTES.map { |attr| self.class.clean_handle(public_send(attr)) }
  end

  def cleaned_known_rangers
    self.class.clean_optional_list(known_rangers)
  end

  def cleaned_known_applicants
    self.class.clean_optional_list(known_applicants)
  end

  def cleaned_first_name
    self.class.clean_single_line(first_name)
  end

  def cleaned_last_name
    self.class.clean_single_line(last_name)
  end

  def cleaned_street
    self.class.clean_single_line(street)
  end

  def cleaned_city
    self.class.clean_single_line(city)
  end

  def cleaned_country
    self.class.clean_single_line(country).upcase
  end

  def state_required?
    ProspectiveApplication::COUNTRIES_WITH_STATES.include?(cleaned_country)
  end

  # Countries without states always store an empty string, never nil.
  def cleaned_state
    return "" unless state_required?

    self.class.clean_single_line(state).upcase
  end

  def cleaned_postal_code
    self.class.clean_single_line(postal_code)
  end

  def cleaned_phone
    PhoneFormatter.e164(phone, cleaned_country.presence || "US")
  end

  def attributes_for_step(step)
    case step.to_s
    when "why_volunteer"
      { why_volunteer: cleaned_why_volunteer }
    when "handles"
      { handles: cleaned_handles.join("\n") }
    when "known_rangers"
      { known_rangers: cleaned_known_rangers }
    when "known_applicants"
      { known_applicants: cleaned_known_applicants }
    when "contact_details"
      {
        first_name: cleaned_first_name,
        last_name: cleaned_last_name,
        street: cleaned_street,
        city: cleaned_city,
        state: cleaned_state,
        postal_code: cleaned_postal_code,
        country: cleaned_country,
        phone: cleaned_phone.to_s
      }
    else
      raise ArgumentError, "Unknown application step: #{step.inspect}"
    end
  end

  def save_step(application, step)
    step_key = step.to_s
    raise ArgumentError, "Unknown application step: #{step.inspect}" unless EDITABLE_STEPS.include?(step_key)

    return false unless valid?(step_key.to_sym)

    assign_step(application, attributes_for_step(step_key))
    application.save!
    true
  end

  # Finishes the application in one locked transaction: saves contact details,
  # recomputes the intake year from today's date, and sets status to pending
  # (cycle open) or queued (cycle closed). Returns false on validation error,
  # :already_submitted if status already moved past complete-application, or
  # :submitted when committed.
  def submit_application(application, today: Current.today)
    return false unless valid?(:contact_details)

    ProspectiveApplication.transaction do
      application.lock!
      return :already_submitted unless application.status_hold_complete_application?

      day = today.to_date
      next_year = IntakeCycle.year_for(day)
      next_status = IntakeCycle.open?(day) ? ProspectiveApplication::STATUS_PENDING : ProspectiveApplication::STATUS_QUEUED

      application.assign_attributes(
        attributes_for_step(:contact_details).merge(year: next_year, status: next_status)
      )
      application.save!
      :submitted
    end
  end

  # Saves a single edited answer from Application Received without changing
  # status or year. Returns false on validation error, :status_changed if the
  # application left pending/queued before the lock, or :saved when committed.
  def save_received_step(application, step)
    step_key = step.to_s
    raise ArgumentError, "Unknown application step: #{step.inspect}" unless EDITABLE_STEPS.include?(step_key)

    return false unless valid?(step_key.to_sym)

    ProspectiveApplication.transaction do
      application.lock!
      return :status_changed unless application.status_pending? || application.status_queued?

      assign_step(application, attributes_for_step(step_key))
      application.save!
      :saved
    end
  end

  # Saves a single hold-resolution step and transitions the application's status
  # in one locked transaction. Returns false on validation error, :status_changed
  # if the status moved before the lock was acquired, or :saved when committed.
  def save_hold_step(application, expected_status:, step:, next_status:, extra_attributes: {})
    step_key = step.to_s
    raise ArgumentError, "Unknown application step: #{step.inspect}" unless EDITABLE_STEPS.include?(step_key)

    return false unless valid?(step_key.to_sym)

    ProspectiveApplication.transaction do
      application.lock!
      return :status_changed unless application.status == expected_status

      assign_step(application, attributes_for_step(step_key).merge(status: next_status).merge(extra_attributes))
      application.save!
      :saved
    end
  end

  private

  # A review of the old answer says nothing about the new one: a changed
  # paragraph goes back to unreviewed, and changed handles drop the flags the
  # coordinators raised against the previous list.
  def assign_step(application, attrs)
    application.assign_attributes(attrs)
    if application.why_volunteer_changed?
      application.why_volunteer_review = ProspectiveApplication::WHY_VOLUNTEER_REVIEW_UNREVIEWED
    end
    application.problem_handles = nil if application.handles_changed?
  end

  def validate_why_volunteer
    cleaned = cleaned_why_volunteer
    if cleaned.blank?
      errors.add(:why_volunteer, "Enter why you wish to become a Ranger.")
    elsif cleaned.length < WHY_MIN_LENGTH
      errors.add(
        :why_volunteer,
        "Your answer to why you wish to become a Ranger must be at least #{WHY_MIN_LENGTH} characters. " \
        "Add a bit more detail and try again."
      )
    elsif cleaned.bytesize > WHY_MAX_BYTES
      errors.add(
        :why_volunteer,
        "Your answer to why you wish to become a Ranger is too long to save. Shorten it and try again."
      )
    end
  end

  def validate_handles
    seen_slots = {}
    rejected_by_normalized = Array(rejected_handles).each_with_object({}) do |handle, map|
      normalized = WordUtils.normalize_word(handle)
      map[normalized] ||= handle if normalized.present?
    end

    HANDLE_ATTRIBUTES.each_with_index do |attr, index|
      slot = index + 1
      cleaned = self.class.clean_handle(public_send(attr))

      if cleaned.blank?
        errors.add(
          attr,
          "Callsign #{slot} can't be blank. Enter a callsign with at least four letters or numbers."
        )
        next
      end

      if cleaned.length > HANDLE_MAX_LENGTH
        errors.add(
          attr,
          "Callsign #{slot} must be #{HANDLE_MAX_LENGTH} characters or fewer. Shorten it and try again."
        )
        next
      end

      if cleaned.match?(RANGER_WORD_PATTERN)
        errors.add(
          attr,
          "Callsign #{slot} cannot include the word \"Ranger\". Remove \"Ranger\" and enter another callsign."
        )
        next
      end

      if cleaned.scan(/[\p{L}\p{N}]/).size < HANDLE_MIN_ALNUM
        errors.add(
          attr,
          "Callsign #{slot} must have at least four letters or numbers. Enter a longer callsign."
        )
        next
      end

      normalized = WordUtils.normalize_word(cleaned)
      if normalized.blank?
        errors.add(
          attr,
          "Callsign #{slot} must use letters or numbers that can form a Ranger handle. Enter another callsign."
        )
        next
      end

      if (rejected = rejected_by_normalized[normalized])
        message = if cleaned == rejected
                    "Callsign #{slot} (\"#{cleaned}\") was already turned down. Enter a different callsign."
                  else
                    "Callsign #{slot} (\"#{cleaned}\") matches \"#{rejected}\", which was already turned down. " \
                    "Enter a different callsign."
                  end
        errors.add(attr, message)
        next
      end

      if (first_slot = seen_slots[normalized])
        errors.add(
          attr,
          "Callsign #{slot} is the same as Callsign #{first_slot}. Enter a different callsign."
        )
      else
        seen_slots[normalized] = slot
      end
    end
  end

  def validate_known_rangers
    cleaned = cleaned_known_rangers
    return if cleaned.length <= KNOWN_PEOPLE_MAX_LENGTH

    errors.add(
      :known_rangers,
      "Rangers You Know must be #{KNOWN_PEOPLE_MAX_LENGTH} characters or fewer. Shorten the list and try again."
    )
  end

  def validate_known_applicants
    cleaned = cleaned_known_applicants
    return if cleaned.length <= KNOWN_PEOPLE_MAX_LENGTH

    errors.add(
      :known_applicants,
      "Other Applicants You Know must be #{KNOWN_PEOPLE_MAX_LENGTH} characters or fewer. Shorten the list and try again."
    )
  end

  def validate_contact_details
    validate_required_text(:first_name, cleaned_first_name, "Legal first name", FIRST_NAME_MAX_LENGTH)
    validate_required_text(:last_name, cleaned_last_name, "Legal last name", LAST_NAME_MAX_LENGTH)
    validate_country
    validate_required_text(:street, cleaned_street, "Street address", STREET_MAX_LENGTH)
    validate_required_text(:city, cleaned_city, "City", CITY_MAX_LENGTH)
    validate_state
    validate_required_text(:postal_code, cleaned_postal_code, "Postal code", POSTAL_CODE_MAX_LENGTH)
    validate_phone
  end

  def validate_required_text(attribute, value, label, max_length)
    if value.blank?
      errors.add(attribute, "Enter your #{label.downcase}.")
    elsif value.length > max_length
      errors.add(attribute, "#{label} must be #{max_length} characters or fewer. Shorten it and try again.")
    end
  end

  def validate_country
    value = cleaned_country
    if value.blank?
      errors.add(:country, "Select your country.")
    elsif value.length > COUNTRY_MAX_LENGTH || !VALID_COUNTRY_CODES.include?(value)
      errors.add(:country, "Select a country from the list.")
    end
  end

  def validate_state
    return unless state_required?

    value = cleaned_state
    noun, country_name = STATE_PROMPTS.fetch(cleaned_country)
    if value.blank?
      errors.add(:state, "Select your #{noun}.")
    elsif !VALID_STATES_BY_COUNTRY.fetch(cleaned_country).include?(value)
      errors.add(:state, "Select a valid #{noun} for #{country_name}.")
    end
  end

  def validate_phone
    if phone.to_s.strip.blank?
      errors.add(:phone, "Enter your phone number.")
      return
    end

    e164 = cleaned_phone
    if e164.nil? || e164.length < PHONE_MIN_LENGTH || e164.length > PHONE_MAX_LENGTH || !Phonelib.valid?(e164)
      errors.add(:phone, PHONE_INVALID_MESSAGE)
    end
  end
end
