# frozen_string_literal: true

# Ticket and Provisions Package class
# Builds up ticketing and provisions packages for a person
class TicketAndProvisionsPackage
  attr_reader :access_documents,
              :tickets,
              :gift_items,
              :lsd_items,
              :credits_earned,
              :year_earned,
              :period,
              :started_at,
              :finished_at,
              :lsd_finished_at,
              :visited_at,
              :provision_records,
              :provisions,
              :provisions_bankable,
              :provisions_banked

  # Initialize the package for a person
  #
  # @param person_id [Integer] The ID of the person
  # @param person_event [PersonEvent, nil] the person's row for Current.year, when the caller has it loaded
  def initialize(person_id, person_event: nil)
    @person_id = person_id
    # The event the credits and a new ticket come from. From September the year's own event is
    # over: the rule event_year and the bulk upload's default source year follow.
    @year_earned = (Current.time.month >= BulkUpload::Handler::SEASON_ROLLOVER_MONTH) ? Current.year : Current.year - 1
    person_event ||= PersonEvent.first_or_new_for_person_year(person_id, Current.year)

    @access_documents = []
    @gift_items = []
    @lsd_items = []
    @tickets = []

    AccessDocument.find_for_query(person_id: person_id).each do |ad|
      case ad.type
      when AccessDocument::GIFT
        @gift_items << ad if ad.available?
      when AccessDocument::LSD, AccessDocument::VEHICLE_PASS_LSD
        @lsd_items << ad if ad.available?
      else
        # Tickets still held for a later event (the off-season list): a claimed
        # or submitted one is this event's, not banked.
        if (ad.type == AccessDocument::STAFF_CREDENTIAL || ad.type == AccessDocument::SPT) &&
           (ad.is_banked? || ad.is_qualified?)
          @tickets << ad
        end
        @access_documents << ad
      end
    end

    @credits_earned = Timesheet.earned_credits_for_year(person_id, @year_earned)
    @period = Setting.get_value(Setting::TICKETING_PERIOD)
    @started_at = person_event.ticketing_started_at
    @finished_at = person_event.ticketing_finished_at
    @lsd_finished_at = person_event.ticketing_lsd_finished_at
    @visited_at = person_event.ticketing_last_visited_at

    build_provisions(person_id)
  end

  # The shift radio and specialized radio grants, for display only: never banked
  # or claimed, so they stay out of provision_records and provisions. Read on
  # demand, since the dashboard builds this package and never shows them.
  def shift_radios = radio_grant_package.shift_radios

  def radio_groups = radio_grant_package.radio_groups

  # The earned provisions that carry over to a later event (the off-season list), soonest to
  # expire first. Read on demand. provisions is what this event's badge gets, so it takes in
  # an allocated provision and leaves out a banked one that sits beside a usable one.
  # The statuses follow Clean Provisions and Bank Provisions: a claimed row was used at the
  # last event, and an available event radio is marked used or expired, never carried over.
  # The announce page follows those tasks, so an available event radio there is one Unbank
  # Provisions made available again or one granted for the coming event: unbanked_radios: true.
  def held_provisions(unbanked_radios: false)
    earned = Provision.bankable.where(person_id: @person_id)
    available = earned.where(status: Provision::AVAILABLE)
    available = available.where.not(type: Provision::EVENT_RADIO) unless unbanked_radios
    earned.where(status: Provision::BANKED).or(available).order(:expires_on, :id).to_a
  end

  # This year's In-Person Training: an applicant's SAP comes with a sign-up.
  # Read on demand, since only an applicant's closed-period page shows it.
  def training_education
    @training_education ||= Training.retrieve_education(@person_id, Position.find(Position::TRAINING), Current.year)
  end

  private

  def radio_grant_package
    @radio_grant_package ||= Provision.build_package(Provision.radio_grants.where(person_id: @person_id))
  end

  # Build up the provisions package.
  # - Combine all provisions types to a single effective type
  # - Indicate if the provisions can be banked, i.e., no allocated provisions present
  # - Provide an expiry date on earned (non-allocated) types. Assume only one earned
  #   type will be present (no earned double meals, showers, etc.)
  #
  # @param person_id [Integer] The ID of the person
  # @return [void]
  def build_provisions(person_id)
    @provision_records = Provision.retrieve_usable_for_person_ids([person_id]).to_a
    # Fall back to banked rows only when nothing is usable this year, so the page matches what the badge export uses.
    if @provision_records.empty?
      @provision_records = Provision.bankable.where(person_id:, status: Provision::BANKED).order(:id).to_a
      banked = @provision_records.any?
    else
      banked = false
    end

    meals_expire = nil
    showers_expire = nil
    radio_expires = nil

    package = Provision.build_package(@provision_records)
    have_allocated = package.have_allocated

    @provision_records.each do |provision|
      case provision.type
      when Provision::MEALS
        meals_expire = provision.expires_on
      when Provision::EVENT_RADIO
        radio_expires = provision.expires_on unless have_allocated
      when Provision::WET_SPOT
        showers_expire = provision.expires_on unless have_allocated
      end
    end

    return unless package.have_meals || package.showers || package.event_radios.positive?

    @provisions = package

    unless have_allocated
      @provisions.meals_expire = meals_expire
      @provisions.showers_expire = showers_expire
      @provisions.event_radio_expire = radio_expires
    end

    @provisions_bankable = !have_allocated
    @provisions_banked = banked
  end
end
