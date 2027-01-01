# frozen_string_literal: true

class ProspectiveApplication < ApplicationRecord
  self.table_name = "prospective_application"
  self.audit_model = true
  self.audit_exclude = %w[created_at updated_at updated_by_person_id updated_by_person_at uuid].freeze

  STATUS_PENDING = "pending"
  STATUS_QUEUED = "queued"
  STATUS_APPROVED = "approved"
  STATUS_CREATED = "created"
  STATUS_MORE_HANDLES = "more-handles"
  STATUS_HANDLE_CHECK = "handle-check"

  STATUS_HOLD_EMAIL_VERIFY = "email-verify"
  STATUS_HOLD_COMPLETE_APPLICATION = "complete-application"

  STATUS_HOLD_AGE_ISSUE = "age-issue"
  STATUS_HOLD_PII_ISSUE = "pii-issue"
  STATUS_HOLD_QUALIFICATION_ISSUE = "qualification-issue"
  STATUS_HOLD_RRN_CHECK = "rrn-check"
  STATUS_HOLD_WHY_RANGER_QUESTION = "why-ranger-question"

  STATUS_REJECT_PRE_BONK = "reject-pre-bonk"
  STATUS_REJECT_UBERBONKED = "reject-uber-bonked"
  STATUS_REJECT_TOO_YOUNG = "reject-too-young"
  STATUS_REJECT_UNQUALIFIED = "reject-unqualified"
  STATUS_REJECT_REGIONAL = "reject-regional"
  STATUS_REJECT_RETURNING_RANGER = "reject-returning-ranger"
  STATUS_DUPLICATE = "duplicate"

  STOP_STATUSES = [
    STATUS_REJECT_PRE_BONK,
    STATUS_REJECT_UBERBONKED,
    STATUS_REJECT_TOO_YOUNG,
    STATUS_REJECT_UNQUALIFIED,
    STATUS_REJECT_REGIONAL,
    STATUS_REJECT_RETURNING_RANGER,
    STATUS_DUPLICATE
  ].freeze

  INCOMPLETE_STATUSES = [
    STATUS_HOLD_EMAIL_VERIFY,
    STATUS_HOLD_COMPLETE_APPLICATION
  ].freeze

  HELD_STATUSES = [
    STATUS_MORE_HANDLES,
    STATUS_HOLD_AGE_ISSUE,
    STATUS_HOLD_PII_ISSUE,
    STATUS_HOLD_QUALIFICATION_ISSUE,
    STATUS_HOLD_RRN_CHECK,
    STATUS_HOLD_WHY_RANGER_QUESTION
  ].freeze

  ALL_STATUSES = [
    STATUS_PENDING,
    STATUS_QUEUED,
    STATUS_HANDLE_CHECK,
    STATUS_APPROVED,
    STATUS_CREATED,
    *INCOMPLETE_STATUSES,
    *HELD_STATUSES,
    *STOP_STATUSES
  ].freeze

  STATUS_LABELS = {
    STATUS_APPROVED => "Awaiting Account Creation",
    STATUS_CREATED => "Account Created",
    STATUS_DUPLICATE => "Duplicate",
    STATUS_HANDLE_CHECK => "Callsign Processing",
    STATUS_HOLD_AGE_ISSUE => "Age Confirmation",
    STATUS_HOLD_COMPLETE_APPLICATION => "Completing Application",
    STATUS_HOLD_EMAIL_VERIFY => "Email Verification",
    STATUS_MORE_HANDLES => "More Handles",
    STATUS_HOLD_QUALIFICATION_ISSUE => "Event Confirmation",
    STATUS_HOLD_RRN_CHECK => "RRN Verification",
    STATUS_HOLD_WHY_RANGER_QUESTION => "Answer Issue",
    STATUS_PENDING => "Awaiting Review",
    STATUS_QUEUED => "Queued",
    STATUS_HOLD_PII_ISSUE => "PII Issue",
    STATUS_REJECT_PRE_BONK => "Pre-Bonked",
    STATUS_REJECT_REGIONAL => "Failed RRN",
    STATUS_REJECT_RETURNING_RANGER => "Returning Ranger",
    STATUS_REJECT_TOO_YOUNG => "Too Young",
    STATUS_REJECT_UBERBONKED => "Uberbonked",
    STATUS_REJECT_UNQUALIFIED => "Lacking Events"
  }.freeze

  # Grouped options for status selects, in workflow order.
  STATUS_OPTIONS = [
    ["Regular Workflow", [
      ["Queued", STATUS_QUEUED],
      ["Awaiting Review", STATUS_PENDING],
      ["In Callsign Processing", STATUS_HANDLE_CHECK],
      ["Awaiting Account Creation", STATUS_APPROVED],
      ["Account Created", STATUS_CREATED]
    ]],
    ["Incomplete", [
      ["Awaiting Email Verification", STATUS_HOLD_EMAIL_VERIFY],
      ["Awaiting Application Completion", STATUS_HOLD_COMPLETE_APPLICATION]
    ]],
    ["On Hold", [
      ["More Handles Requested", STATUS_MORE_HANDLES],
      ["Personal Info Issue", STATUS_HOLD_PII_ISSUE],
      ["Awaiting Event Confirmation", STATUS_HOLD_QUALIFICATION_ISSUE],
      ["Awaiting Age Confirmation", STATUS_HOLD_AGE_ISSUE],
      ["Awaiting RRN Verification", STATUS_HOLD_RRN_CHECK],
      ["Why Ranger Answer Issue", STATUS_HOLD_WHY_RANGER_QUESTION]
    ]],
    ["Rejected", [
      ["Duplicate Application", STATUS_DUPLICATE],
      ["Failed RRN Verification", STATUS_REJECT_REGIONAL],
      ["Lacking Event Experience", STATUS_REJECT_UNQUALIFIED],
      ["Pre-Bonked", STATUS_REJECT_PRE_BONK],
      ["Returning Ranger", STATUS_REJECT_RETURNING_RANGER],
      ["Too Young", STATUS_REJECT_TOO_YOUNG],
      ["Uberbonked", STATUS_REJECT_UBERBONKED]
    ]]
  ].freeze

  # DaisyUI badge colors per status.
  STATUS_COLORS = {
    STATUS_APPROVED => "success",
    STATUS_CREATED => "success",
    STATUS_DUPLICATE => "error",
    STATUS_HANDLE_CHECK => "neutral",
    STATUS_HOLD_AGE_ISSUE => "warning",
    STATUS_HOLD_COMPLETE_APPLICATION => "neutral",
    STATUS_HOLD_EMAIL_VERIFY => "neutral",
    STATUS_MORE_HANDLES => "warning",
    STATUS_HOLD_QUALIFICATION_ISSUE => "warning",
    STATUS_HOLD_RRN_CHECK => "warning",
    STATUS_HOLD_WHY_RANGER_QUESTION => "warning",
    STATUS_PENDING => "info",
    STATUS_QUEUED => "neutral",
    STATUS_HOLD_PII_ISSUE => "warning",
    STATUS_REJECT_PRE_BONK => "error",
    STATUS_REJECT_REGIONAL => "error",
    STATUS_REJECT_RETURNING_RANGER => "error",
    STATUS_REJECT_TOO_YOUNG => "error",
    STATUS_REJECT_UBERBONKED => "error",
    STATUS_REJECT_UNQUALIFIED => "error"
  }.freeze

  STATUSES_THAT_SEND_EMAIL = [
    STATUS_APPROVED,
    STATUS_HOLD_AGE_ISSUE,
    STATUS_HOLD_QUALIFICATION_ISSUE,
    STATUS_HOLD_RRN_CHECK,
    STATUS_HOLD_WHY_RANGER_QUESTION,
    STATUS_MORE_HANDLES,
    STATUS_HOLD_PII_ISSUE,
    STATUS_REJECT_REGIONAL,
    STATUS_REJECT_RETURNING_RANGER,
    STATUS_REJECT_TOO_YOUNG,
    STATUS_REJECT_UNQUALIFIED
  ].freeze

  EXPERIENCE_BRC1 = "brc1"
  EXPERIENCE_BRC1R1 = "brc1r1"
  EXPERIENCE_BRC2 = "brc2"
  EXPERIENCE_NONE = "none"

  EXPERIENCE_LABELS = {
    EXPERIENCE_NONE => "None",
    EXPERIENCE_BRC1 => "BRC1",
    EXPERIENCE_BRC1R1 => "BRC1 + R1",
    EXPERIENCE_BRC2 => "BRC2"
  }.freeze

  WHY_VOLUNTEER_REVIEW_OKAY = "okay"
  WHY_VOLUNTEER_REVIEW_PROBLEM = "problem"
  WHY_VOLUNTEER_REVIEW_UNREVIEWED = "unreviewed"

  WHY_VOLUNTEER_REVIEW_LABELS = {
    WHY_VOLUNTEER_REVIEW_OKAY => "Okay",
    WHY_VOLUNTEER_REVIEW_PROBLEM => "Problem",
    WHY_VOLUNTEER_REVIEW_UNREVIEWED => "Unreviewed"
  }.freeze

  # Column labels for the audit log display. Salesforce columns are pseudo
  # columns that only appear in imported audit records.
  COLUMN_LABELS = {
    "status" => "Status",
    "events_attended" => "Events Attended",
    "first_name" => "First Name",
    "last_name" => "Last Name",
    "year" => "Event Year",
    "email" => "Email",
    "email_verification_sent_at" => "Email Verification Sent At",
    "bpguid" => "BPGUID",
    "is_over_18" => "Is Over 18?",
    "why_volunteer" => "Why Ranger?",
    "why_volunteer_review" => "Why Ranger Review",
    "review_person_id" => "Reviewed By",
    "reviewed_at" => "Reviewed At",
    "known_rangers" => "Known Rangers",
    "known_applicants" => "Known Applicants",
    "handles" => "Handles",
    "rejected_handles" => "Rejected Handles",
    "approved_handle" => "Approved Handle",
    "regional_experience" => "Regional Experience",
    "regional_callsign" => "Regional Callsign",
    "experience" => "Experience",
    "street" => "Street",
    "city" => "City",
    "state" => "State",
    "postal_code" => "Postal Code",
    "country" => "Country",
    "phone" => "Phone",
    "emergency_contact" => "Emergency Contact",
    "assigned_person_id" => "Assigned Person",
    "prospective_questionnaire_id" => "Questionnaire Version",
    "salesforce_status" => "Salesforce Status",
    "salesforce_type" => "Application Type"
  }.freeze

  # How many calendar years before the intake year still qualify.
  QUALIFIED_ATTENDANCE_WINDOW = 10

  HANDLE_ISSUE_REGEXPS = [
    [/\branger\b/i, 'The word "Ranger" detected - remove the word.'],
    [/[,"!()]/, "Punctuation (commas, periods, double quote, exclamations, parentheses) detected - remove all punctuations. Dashes are okay IF its part of the actual handle"]
  ].freeze

  # Statuses of existing accounts a submitted handle may conflict with.
  HANDLE_CONFLICT_STATUSES = [
    Person::ACTIVE, Person::INACTIVE, Person::INACTIVE_EXTENSION, Person::PROSPECTIVE, Person::ALPHA
  ].freeze

  # The account created from this approved application.
  belongs_to :person, optional: true
  # Account potentially associated with the applicant. Used to detect
  # returning Rangers or past prospectives who applied again.
  has_one :bpguid_person, -> { where.not(bpguid: [nil, ""]) },
          class_name: "Person", primary_key: :bpguid, foreign_key: :bpguid
  belongs_to :assigned_person, class_name: "Person", optional: true
  belongs_to :review_person, class_name: "Person", optional: true
  belongs_to :updated_by_person, class_name: "Person", optional: true
  belongs_to :prospective_questionnaire, optional: true

  has_many :notes, class_name: "ProspectiveApplicationNote", dependent: :delete_all
  has_many :audit_logs, class_name: "ProspectiveApplicationLog", dependent: :delete_all
  has_many :mail_logs, -> { order(:created_at, :id) }

  BASIC_INCLUDES = [:person, :bpguid_person, :assigned_person, :updated_by_person, :review_person,
                    :prospective_questionnaire].freeze
  FULL_INCLUDES = (BASIC_INCLUDES + [{ notes: :person }, { audit_logs: :person }, { mail_logs: :sender }]).freeze

  serialize :rejected_handles, coder: JSON
  serialize :problem_handles, coder: JSON

  # Set by #screen_handles for display; not persisted.
  attr_reader :screened_handles

  # Public key for the applicant's link (/volunteer/:id). Rows older than the
  # column were given one by its migration.
  attribute :uuid, default: -> { SecureRandom.uuid_v7 }

  EMAIL_VERIFICATION_TOKEN_LIFETIME = 7.days
  EMAIL_RESEND_COOLDOWN = 1.hour

  # Bytes of the HMAC kept in the email-verification link: 128 bits.
  EMAIL_VERIFICATION_MAC_BYTES = 16

  normalizes :email, with: ->(value) { value.strip.downcase }
  normalizes :bpguid, with: ->(value) { value.strip.presence }

  validates :email, :year, presence: true
  validates :uuid, presence: true, if: -> { new_record? || will_save_change_to_uuid? }
  validates :bpguid, presence: true, if: -> { salesforce_id.present? }
  validates :status, inclusion: { in: ALL_STATUSES }
  # Only on a change, so a row holding a legacy code still saves its other fields.
  validates :experience, inclusion: { in: EXPERIENCE_LABELS.keys, message: "Experience Type must be one of the listed choices." },
                         if: :will_save_change_to_experience?

  # Enforced only when a VC edits the personal-info section; imported
  # applications legitimately arrive with blank fields (the PII-issue flow).
  with_options on: :personal_info do
    validates :first_name, :last_name, :street, :city, :postal_code, :country, presence: true
    validates :phone, presence: true, length: { minimum: 9 }
    validates :email, format: { with: URI::MailTo::EMAIL_REGEXP, message: Person::EMAIL_MESSAGE }
    # On every save, not only a change: the address exists to become the
    # account's, and Create Prospectives would refuse it there.
    validate :email_is_sendable
    validate :state_required_for_country
  end

  before_update :stamp_updated_by
  after_update :record_update_log

  class << self
    # Calendar years before the given intake year that satisfy the attendance
    # requirement. 2020 and 2021 had no official event and do not count.
    def qualifying_years(year)
      ((year - QUALIFIED_ATTENDANCE_WINDOW)..(year - 1)).to_a - EventYearSpan::PANDEMIC_YEARS
    end

    # Derive the BRC experience code from an array of attended event years
    # (excluding non-official pandemic years).
    def experience_for_years(years)
      count = Array(years).map(&:to_i).uniq.reject { |year| EventYearSpan::PANDEMIC_YEARS.include?(year) }.size
      case count
      when 0 then EXPERIENCE_NONE
      when 1 then EXPERIENCE_BRC1
      else EXPERIENCE_BRC2
      end
    end

    # Application matched by an email-verification token, or nil when the token
    # is expired, altered, non-string, or the application has already left
    # email-verify.
    def find_by_email_verification_token(token)
      return nil unless token.is_a?(String) && token.match?(/\A[0-9a-z]{1,13}-[\w-]{22}\z/)

      application = find_by(id: token.split("-", 2).first.to_i(36), status: STATUS_HOLD_EMAIL_VERIFY)
      return nil unless application
      return nil unless ActiveSupport::SecurityUtils.secure_compare(application.email_verification_token, token)

      sent_at = application.email_verification_sent_at || application.created_at
      application if Current.time < sent_at + EMAIL_VERIFICATION_TOKEN_LIFETIME
    end

    def email_verification_key
      @email_verification_key ||=
        Rails.application.key_generator.generate_key("prospective_application/email_verification", 32)
    end

    # Newest non-duplicate application for an address in the given intake year.
    def latest_for_intake(email:, year:)
      where(year:, email:)
        .where.not(status: STATUS_DUPLICATE)
        .order(created_at: :desc, id: :desc)
        .first
    end

    # Applications approved for this year and awaiting account creation.
    def retrieve_approved
      where(status: STATUS_APPROVED, year: Current.year).order(:id)
    end

    def find_for_query(year: nil, status: nil, contact: nil, person_id: nil)
      sql = includes(BASIC_INCLUDES)
      sql = sql.where(year:) if year.present?
      sql = sql.where(status:) if status.present?
      sql = sql.where(person_id:) if person_id.present?

      if contact.present?
        sql = if contact.include?("@")
                sql.where(email: contact)
              else
                sql.where("CONCAT(first_name, ' ', last_name) LIKE ?", "%#{sanitize_sql_like(contact)}%")
              end
      end

      sql.order(contact.present? ? :last_name : :id)
    end

    # Search by application id (A-NNN), Salesforce id (R-NNNN), email,
    # BPGUID, UUID, or name.
    def search_for_applications(query)
      case query
      when /\A[Aa]-/
        where(id: query.sub(/\A[Aa]-/, "")).to_a
      when /\A[Rr]-/
        where(salesforce_name: query).order(year: :desc, id: :desc).to_a
      when /@/
        where(email: query).order(year: :desc, id: :desc).to_a
      when /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/i
        where(bpguid: query).or(where(uuid: query)).order(year: :desc, id: :desc).to_a
      else
        where("CONCAT(first_name, ' ', last_name) LIKE ?", "%#{sanitize_sql_like(query)}%")
          .order(year: :desc, last_name: :asc, id: :asc)
          .to_a
      end
    end
  end

  def initialize_dup(other)
    super
    self.uuid = SecureRandom.uuid_v7
  end

  def application_id
    "A-#{id}"
  end

  # Returns the prompt and help text for one fixed application question using
  # this application's questionnaire version (or the currently active version
  # if none was recorded), with {{year}} filled in and HTML escaped as text.
  def question_wording(key)
    questionnaire = prospective_questionnaire || ProspectiveQuestionnaire.active_version
    questionnaire&.wording_for(key, year: attendance_year)
  end

  def full_name
    [first_name, last_name].compact_blank.join(" ")
  end

  def display_name
    full_name.presence || email
  end

  def salesforce_application?
    salesforce_id.present? || salesforce_name.present?
  end

  def source_label
    salesforce_application? ? "Salesforce" : "Web Form"
  end

  def last_updated_at
    updated_by_person_at || updated_at
  end

  def related_applications
    clauses = []
    clauses << self.class.where(bpguid:) if bpguid.present?
    clauses << self.class.where(email:) if email.present?
    return self.class.none if clauses.empty?

    clauses.reduce(:or).where.not(id:).order(:year)
  end

  # -- Event attendance --------------------------------------------------

  def events_attended
    value = super
    value == "None" ? "" : value
  end

  def events_attended=(value)
    super(value == "None" ? "" : value.to_s)
  end

  def all_events
    events_attended.blank? ? [] : events_attended.split(";").map(&:to_i)
  end

  # Non-pandemic events used for review display & qualification checks.
  def non_pandemic_events
    all_events - EventYearSpan::PANDEMIC_YEARS
  end

  # Events recent enough to qualify for this application's intake year.
  def qualified_events
    qualifying = self.class.qualifying_years(attendance_year)
    all_events.select { |event_year| qualifying.include?(event_year) }
  end

  # Non-pandemic events earlier than this application's qualifying window.
  def old_events
    earliest = self.class.qualifying_years(attendance_year).first
    non_pandemic_events.select { |event_year| event_year < earliest }
  end

  def have_pandemic_years?
    all_events.intersect?(EventYearSpan::PANDEMIC_YEARS)
  end

  # Attended at least one qualifying calendar year before this application's
  # intake year.
  def qualified_event_year?
    qualified_events.any?
  end

  def brc_experience_okay?
    qualified_event_year?
  end

  def experience_issue
    if non_pandemic_events.empty?
      "NO QUALIFIED EVENT YEARS LISTED"
    elsif !qualified_event_year?
      "No qualifying event within the last #{QUALIFIED_ATTENDANCE_WINDOW} years"
    end
  end

  # -- Status ------------------------------------------------------------

  def status_label
    STATUS_LABELS[status] || "Bug [#{status}]"
  end

  def stop_status?
    STOP_STATUSES.include?(status)
  end

  def held_status?
    HELD_STATUSES.include?(status)
  end

  def incomplete?
    INCOMPLETE_STATUSES.include?(status)
  end

  def processing_callsign?
    status == STATUS_HANDLE_CHECK || status == STATUS_MORE_HANDLES
  end

  def bonked?
    status == STATUS_REJECT_PRE_BONK || status == STATUS_REJECT_UBERBONKED
  end

  def status_pending? = status == STATUS_PENDING
  def status_queued? = status == STATUS_QUEUED
  def status_approved? = status == STATUS_APPROVED
  def status_created? = status == STATUS_CREATED
  def status_duplicate? = status == STATUS_DUPLICATE
  def status_handle_check? = status == STATUS_HANDLE_CHECK
  def status_more_handles? = status == STATUS_MORE_HANDLES
  def status_hold_email_verify? = status == STATUS_HOLD_EMAIL_VERIFY
  def status_hold_complete_application? = status == STATUS_HOLD_COMPLETE_APPLICATION
  def status_hold_pii_issue? = status == STATUS_HOLD_PII_ISSUE
  def status_hold_qualification_issue? = status == STATUS_HOLD_QUALIFICATION_ISSUE
  def status_hold_age_issue? = status == STATUS_HOLD_AGE_ISSUE
  def status_hold_rrn_check? = status == STATUS_HOLD_RRN_CHECK
  def status_hold_why_ranger_question? = status == STATUS_HOLD_WHY_RANGER_QUESTION

  # Rejected, marked duplicate, or the account exists — decision actions are closed.
  def finalized? = stop_status? || status_created?

  # Nothing left to review: finalized, or approved and awaiting account creation.
  def decided? = finalized? || status_approved?

  # -- Email resend cooldown -----------------------------------------------

  def email_verification_resend_available_at
    return nil if email_verification_sent_at.blank?

    email_verification_sent_at + EMAIL_RESEND_COOLDOWN
  end

  # The identifier in the email-verification link (/volunteer/confirm/:id):
  # the row id in base 36, then a truncated HMAC of the id and the address,
  # about 30 characters where a Rails signed token ran past 150. Nothing is
  # stored: the link dies when the application leaves email-verify, when its
  # address changes, or a week after the confirmation email was last sent.
  def email_verification_token
    mac = OpenSSL::HMAC.digest("SHA256", self.class.email_verification_key, "#{id}|#{email}")
    "#{id.to_s(36)}-#{Base64.urlsafe_encode64(mac.first(EMAIL_VERIFICATION_MAC_BYTES), padding: false)}"
  end

  def can_resend_email_verification?(now: Current.time)
    available_at = email_verification_resend_available_at
    available_at.nil? || now >= available_at
  end

  def last_application_link_sent_at
    audit_logs
      .where(action: ProspectiveApplicationLog::ACTION_APPLICATION_LINK_SENT)
      .order(created_at: :desc, id: :desc)
      .pick(:created_at)
  end

  def can_resend_application_link?(now: Current.time)
    last_sent = last_application_link_sent_at
    last_sent.nil? || now >= last_sent + EMAIL_RESEND_COOLDOWN
  end

  # Whole minutes until the link may be emailed again; nil when it may be now.
  def application_link_wait_minutes(now: Current.time)
    last_sent = last_application_link_sent_at
    return nil if last_sent.nil?

    minutes = ((last_sent + EMAIL_RESEND_COOLDOWN - now) / 60).ceil
    minutes if minutes.positive?
  end

  # -- Applicant email transitions (VolunteerApplication sends the mail) ---

  # Moves an email-verify application to complete-application and logs the
  # link send. False when it has already left email-verify.
  def confirm_email!
    self.class.transaction do
      lock!
      return false unless status_hold_email_verify?

      update!(status: STATUS_HOLD_COMPLETE_APPLICATION)
      ProspectiveApplicationLog.record(id, ProspectiveApplicationLog::ACTION_APPLICATION_LINK_SENT, { "email" => email })
      true
    end
  end

  # Restarts the verification cooldown and logs the send.
  # @return [Symbol] :sent, :cooldown inside the hour, or :status_changed
  def resend_email_verification!
    self.class.transaction do
      lock!
      return :status_changed unless status_hold_email_verify?
      return :cooldown unless can_resend_email_verification?

      update!(email_verification_sent_at: Current.time)
      ProspectiveApplicationLog.record(id, ProspectiveApplicationLog::ACTION_EMAIL_VERIFICATION_SENT, { "email" => email })
      :sent
    end
  end

  # Logs an application-link send unless one was logged within the hour.
  # @return [Boolean] whether the link may be sent now
  def record_application_link_sent!
    self.class.transaction do
      lock!
      next false unless can_resend_application_link?

      ProspectiveApplicationLog.record(id, ProspectiveApplicationLog::ACTION_APPLICATION_LINK_SENT, { "email" => email })
      true
    end
  end

  # -- Associated accounts -------------------------------------------------

  def existing_account
    person ||
      (bpguid_person if bpguid.present?) ||
      (Person.find_by(email:) if email.present?)
  end

  def same_bpguid?(other_bpguid)
    bpguid.present? && other_bpguid.present? && bpguid.casecmp?(other_bpguid)
  end

  # Whether an account is the applicant's own: the BPGUIDs match, or it is the
  # account at the application's email (a web application has no BPGUID unless
  # its account did).
  def own_account?(person)
    return false if person.nil?

    same_bpguid?(person.bpguid) || (email.present? && person.email.to_s.casecmp?(email))
  end

  def returning_applicant?
    existing_account&.status == Person::PAST_PROSPECTIVE
  end

  def uberbonked_previously?
    existing_account&.status == Person::UBERBONKED
  end

  def returning_ranger?
    [Person::ACTIVE, Person::INACTIVE, Person::INACTIVE_EXTENSION, Person::RETIRED].include?(existing_account&.status)
  end

  # -- Reviews -------------------------------------------------------------

  def experience_label
    EXPERIENCE_LABELS[experience] || "Bug: Unknown Experience [#{experience}]"
  end

  def experience_none?
    experience == EXPERIENCE_NONE
  end

  def why_volunteer_review_label
    WHY_VOLUNTEER_REVIEW_LABELS[why_volunteer_review] || "Bug [#{why_volunteer_review}]"
  end

  # -- Personal info -------------------------------------------------------

  # Countries where a blank state/province is considered an issue.
  COUNTRIES_WITH_STATES = %w[US CA AU].freeze

  # Which PII fields are blank. Support function for the PII issue email.
  def blank_personal_info
    fields = []
    fields << "Street Address" if street.blank?
    fields << "City" if city.blank?

    if country.blank?
      fields << "Country"
    elsif COUNTRIES_WITH_STATES.include?(country) && state.blank?
      fields << (country == "US" ? "State" : "Province")
    end

    fields << "Zip / Postal Code" if postal_code.blank?
    fields << "Telephone number" if phone.blank?
    fields
  end

  def personal_info_issues?
    %w[street city postal_code country phone].any? { |field| self[field].blank? } ||
      (COUNTRIES_WITH_STATES.include?(country) && state.blank?)
  end

  # Whether a VC can approve the application from the Personal Info stage: a
  # callsign is already approved, personal information has nothing missing, and
  # the application is either still on PII hold or back in pending after a fix.
  def ready_to_approve_after_pii?
    (status_pending? || status_hold_pii_issue?) && approved_handle.present? && !personal_info_issues?
  end

  # -- Handles ---------------------------------------------------------------

  def handles=(value)
    if value.blank?
      super("")
    else
      lines = value.gsub("\r\n", "\n").delete("\r").split("\n")
      super(lines.reject { |line| line.strip.empty? }.join("\n"))
    end
  end

  def handle_list
    handles.blank? ? [] : handles.split("\n")
  end

  # All handle strings recorded across every prior rejection round.
  def rejected_handle_list
    Array(rejected_handles).flat_map { |entry| Array(entry["handles"]) if entry.is_a?(Hash) }.compact_blank
  end

  def handle_list_issues
    HANDLE_ISSUE_REGEXPS.filter_map { |regexp, issue| issue if handles.match?(regexp) }
  end

  # Move the current handle submissions onto the rejection history.
  def record_rejections(message)
    return if handle_list.empty?

    rejection = {
      "rejected_at" => Time.zone.now.to_s,
      "handles" => handle_list,
      "message" => message,
      "rejected_by_id" => Current.person_id
    }

    self.rejected_handles = [rejection, *rejected_handles]
    self.handles = ""
  end

  # Check each submitted handle against handle reservations and existing
  # accounts. Results land in #screened_handles for display.
  def screen_handles
    normalized_handles = handle_list.index_with { |handle| WordUtils.normalize_word(handle) }

    people = Person
               .where(callsign_normalized: normalized_handles.values)
               .where(status: HANDLE_CONFLICT_STATUSES).or(
                 Person.where(callsign_normalized: normalized_handles.values, vintage: true))
               .select(:id, :callsign, :status, :bpguid, :email, :callsign_normalized)
               .index_by(&:callsign_normalized)
    reservations = HandleReservation
                     .active
                     .where(normalized_handle: normalized_handles.values)
                     .order(:handle)
                     .group_by(&:normalized_handle)

    @screened_handles = normalized_handles.map do |handle, normalized|
      existing_person = people[normalized]
      {
        handle: handle,
        reserved_handles: reservations[normalized] || [],
        existing_person: existing_person,
        is_applicant: own_account?(existing_person)
      }
    end
  end

  private

  def attendance_year
    year || IntakeCycle.year_for
  end

  # Person's own check: asked only once Rails' pattern passes, so the field
  # says Person::EMAIL_MESSAGE once.
  def email_is_sendable
    return unless URI::MailTo::EMAIL_REGEXP.match?(email)

    errors.add(:email, Person::EMAIL_MESSAGE) unless EmailAddresses.sendable?(email)
  end

  def state_required_for_country
    if COUNTRIES_WITH_STATES.include?(country) && state.blank?
      errors.add(:state, "State is required for the selected country.")
    end
  end

  def stamp_updated_by
    person_id = Current.person_id
    return unless person_id

    if will_save_change_to_why_volunteer_review?
      self.reviewed_at = Time.zone.now
      self.review_person_id = person_id
    end

    self.updated_by_person_id = person_id
    self.updated_by_person_at = Time.zone.now
  end

  def record_update_log
    changes = audited_values
    return if changes.empty?

    ProspectiveApplicationLog.record(id, ProspectiveApplicationLog::ACTION_UPDATED, changes)
  end
end
