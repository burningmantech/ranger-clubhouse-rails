# frozen_string_literal: true

# Computes the six Task Rail items, active stage, next-task pointer, duty bar,
# and panel inputs for /hq/:person_id/shift-manage from already-loaded records.
# Runs no queries and writes nothing.
class HqShiftDesk
  include DateTimeHelper

  Task = Data.define(:key, :title, :icon, :state, :status, :panel)
  RadiosToGive = Data.define(:count, :kind)
  OwnMeals = Data.define(:status, :notice)

  TASKS = {
    messages: ["Messages", "envelope"],
    review: ["Timesheet Review", "clipboard-check"],
    shift: ["Shift", "person-walking"],
    gear: ["Radios & Gear", "walkie-talkie"],
    pogs: ["Meals & Showers", "utensils"],
    site: ["Site Check-Out", "right-from-bracket"]
  }.freeze

  TASK_KEYS = TASKS.keys.freeze
  SAID_KEYS = %w[no_radio no_pog coming_back leaving resumed].freeze
  MEAL_POGS = [PersonPog::POG_MEAL, PersonPog::POG_HALF_MEAL].freeze

  # Positions whose shifts do not receive meal pogs from the HQ Window.
  OWN_MEAL_POSITIONS = begin
    mentor = OwnMeals.new(
      status: "The Mentors give the pogs",
      notice: "Mentor shifts get their meal pogs from the Mentors, not the HQ Window."
    )
    sandman = OwnMeals.new(
      status: "Sandman gives the pogs",
      notice: "Sandman shifts get their meal pogs from their Cadre, not the HQ Window."
    )
    gerlach = OwnMeals.new(
      status: "Eats at Bruno's",
      notice: "Gerlach Patrol eats at Bruno's for free, so these shifts get no meal pog."
    )
    {
      Position::MENTOR => mentor,
      Position::MENTOR_APPRENTICE => mentor,
      Position::MENTOR_MITTEN => mentor,
      Position::MENTOR_LEAD => mentor,
      Position::MENTOR_KHAKI => mentor,
      Position::MENTOR_SHORT => mentor,
      Position::SANDMAN => sandman,
      Position::GERLACH_PATROL => gerlach,
      Position::GERLACH_PATROL_LEAD => gerlach,
      Position::GERLACH_PATROL_GREEN_DOT => gerlach,
      Position::GERLACH_PATROL_LONG => gerlach
    }.freeze
  end

  ONE_POG_SECONDS = (5.hours + 30.minutes).to_i
  TWO_POGS_SECONDS = 10.hours.to_i

  attr_reader :tasks, :stage, :next_key, :duty,
              :entries_to_review, :entry_to_confirm, :shift_slot, :imminent_slots,
              :radios_to_give, :assets_to_collect, :pogs_due, :given_meal_pogs,
              :shift_seconds, :ended_shift_chain, :outstanding, :own_meals

  # Parse comma-separated session-only "said" tokens, ignoring unknown values
  # and invalid encodings.
  def self.parse_said(value)
    return Set.new unless value.is_a?(String) && value.valid_encoding?

    value.split(",").filter_map { |token| token.strip if SAID_KEYS.include?(token.strip) }.to_set
  end

  # Caller never passes an ended_entry while the person is on duty.
  def initialize(person:, on_duty_entry:, ended_entry:, timesheets:, slots:,
                 undelivered_count:, event_info:, has_meal_pass:, assets:, returned_assets:, pogs:,
                 task: nil, from: nil, said: nil, form: nil, start_block: nil)
    @person = person
    @on_duty_entry = on_duty_entry
    @ended_entry = ended_entry
    @timesheets = timesheets.to_a
    @timesheets_by_id = @timesheets.index_by(&:id)
    @slots = slots
    @undelivered_count = person.is_applicant? ? 0 : undelivered_count.to_i
    @event_info = event_info
    @has_meal_pass = has_meal_pass
    @assets = assets.to_a
    @returned_assets = returned_assets.to_a
    @pogs = pogs.to_a
    @task = parse_task_key(task)
    @from = parse_task_key(from)
    @said = self.class.parse_said(said)
    @form = form.is_a?(String) ? form : nil
    @start_block = start_block

    compute_state
  end

  def more_sign_ups? = @remaining_slots.any?

  def remaining_sign_up_count = @remaining_slots.size

  def next_sign_up_summary = @remaining_slots.any? ? format_next_sign_up(@remaining_slots.first) : nil

  def split? = @split

  def just_started_shift? = @started || @split

  def leaving? = said?("leaving")

  def may_start? = @person.on_site && @person.can_work? && @start_block.nil?

  def warn_no_shift_started?
    @shift_slot.present? && @on_duty_entry.nil? && @ended_entry.nil? && can_start?
  end

  def burn_perimeter?
    @on_duty_entry&.position_id == Position::BURN_PERIMETER
  end

  def total_meal_pogs_owed = @pogs_owed + @given_meal_pogs

  def said_param = @said.any? ? @said.to_a.join(",") : nil

  def said_with(token) = (@said | [token]).to_a.join(",")

  def said_without(token) = (@said - [token]).to_a.join(",").presence

  def next_task = @next_key && find_task(@next_key)

  def next_other_task(key)
    ordered_from(next_key_after(key)).find { |task| task.state == :open && task.key != key }
  end

  def next_key_after(key) = TASK_KEYS[(TASK_KEYS.index(key) + 1) % TASK_KEYS.size]

  def outstanding_summary
    @outstanding.map { |_, label| label.sub(/\A[A-Z]/, &:downcase) }.join(", ")
  end

  def kept_asset_line(row)
    "Keeps #{asset_label(row.asset)} until the end of the #{row.asset.shift_only ? "shift" : "event"}."
  end

  def held_radio_barcodes = held_radios.map { |row| row.asset.barcode }

  def assets_kept = @assets - @assets_to_collect

  def granted_radio?(row) = @granted_group_ids.include?(row.asset.asset_group_id)

  def radio_group_out?(group)
    held_radios.any? { |row| event_radio?(row) && row.asset.asset_group_id == group.id }
  end

  # A specialized radio takes the place of an event radio (compute_needed_radios).
  def specialized_radio_out? = @radio_accounting.granted_radios.positive?

  def event_radios_out?
    @event_radio_count.positive? && @radio_accounting.event_radios >= @event_radio_count
  end

  def asset_label(asset, capitalized: false, short: false)
    if asset.type == Asset::TYPE_RADIO
      text = if short
               "radio #{asset.barcode}"
             else
               "#{asset.shift_only ? "shift" : "event"} radio #{asset.barcode}"
             end
      capitalized ? text.sub(/\A./, &:upcase) : text
    else
      "#{AssetManagement::RecordsHelper::ASSET_TYPE_LABELS.fetch(asset.type, asset.type)} #{asset.barcode}"
    end
  end

  def shift_slot_clock_time = @shift_slot && slot_clock_time(@shift_slot)

  def slot_clock_time_for(slot) = slot_clock_time(slot)

  def shift_slot_timing
    return nil unless @shift_slot

    minutes = ((@shift_slot.slot_begins - Current.time) / 60.0).round
    if minutes.positive?
      ["Starts", "In #{minutes} #{"minute".pluralize(minutes)}"]
    elsif minutes.zero?
      ["Starts", "Now"]
    else
      ["Started", "#{minutes.abs} #{"minute".pluralize(minutes.abs)} ago"]
    end
  end

  private

  def compute_state
    compute_shift_facts
    compute_gear_facts
    compute_pog_facts
    @outstanding = build_outstanding
    @tasks = [
      build_messages_task,
      build_review_task,
      build_shift_task,
      build_gear_task,
      build_pogs_task,
      build_site_task
    ]
    @stage = select_stage
    @next_key = select_next_key
    @duty = build_duty
  end

  def compute_shift_facts
    just_started = @on_duty_entry.present? && (ShiftManage.just_started?(@on_duty_entry) || said?("resumed"))
    @split = just_started && @on_duty_entry.previous_timesheet_id.present?
    @started = just_started && !@split

    # Resolve through the already-loaded timesheets list so associations and
    # check_times warnings come from Timesheet.find_for_query without querying.
    confirm_candidate = if @split
                          @timesheets_by_id[@on_duty_entry.previous_timesheet_id]
                        elsif @ended_entry
                          @timesheets_by_id[@ended_entry.id] || @ended_entry
                        end
    @entry_to_confirm = confirm_candidate&.verification_required? ? confirm_candidate : nil
    @entries_to_review = @timesheets.select do |entry|
      entry.off_duty.present? && entry.verification_required? && entry.id != @entry_to_confirm&.id
    end

    excluded_slots = (@timesheets.filter_map(&:slot_id) + [@ended_entry&.slot_id, @on_duty_entry&.slot_id]).compact.uniq
    @imminent_slots = @slots&.imminent.to_a.reject { |slot| excluded_slots.include?(slot.slot_id) }
    upcoming = @slots&.upcoming.to_a.reject { |slot| excluded_slots.include?(slot.slot_id) }
    @shift_slot = @imminent_slots.first
    @remaining_slots = @imminent_slots + upcoming
    @ended_shift_chain = build_ended_shift_chain
  end

  def compute_gear_facts
    @granted_group_ids = @event_info&.radio_groups.to_a.map(&:id)
    @event_radio_count = @event_info&.event_radio_count.to_i
    @shift_radio_count = @event_info&.shift_radio_count.to_i
    @radio_accounting = RadioAccounting.accounting(@assets, @event_radio_count,
                                                   granted_group_ids: @granted_group_ids)
    @assets_to_collect = compute_assets_to_collect
    @needed_radios = compute_needed_radios
    @radios_to_give = if @needed_radios && !burn_perimeter? && !said?("no_radio")
                        @needed_radios
                      end
  end

  def compute_pog_facts
    entry = @on_duty_entry || @ended_entry
    @own_meals = entry && OWN_MEAL_POSITIONS[entry.position_id]
    @shift_seconds = @ended_shift_chain.sum(&:duration)
    chain_ids = @ended_shift_chain.filter_map(&:id)
    @given_meal_pogs = @pogs.count do |pog|
      chain_ids.include?(pog.timesheet_id) &&
        MEAL_POGS.include?(pog.pog) &&
        pog.status != PersonPog::STATUS_CANCELLED
    end

    raw_due = if @shift_seconds >= TWO_POGS_SECONDS
                2
              elsif @shift_seconds >= ONE_POG_SECONDS
                1
              else
                0
              end
    @pogs_owed = [raw_due - @given_meal_pogs, 0].max
    @pogs_due = (@ended_entry.nil? || @own_meals || @has_meal_pass) ? 0 : @pogs_owed
  end

  # --- Task builders (one per row in the desk table) -----------------------

  def build_messages_task
    if @person.is_applicant?
      task_for(:messages, :none, "No mailbox here", :messages_none)
    elsif @undelivered_count.positive?
      task_for(:messages, :open, "#{@undelivered_count} to deliver", :messages)
    else
      task_for(:messages, :done, "None to deliver", :messages_none)
    end
  end

  def build_review_task
    if @entries_to_review.any?
      count = @entries_to_review.size
      task_for(:review, :open, "#{count} #{"entry".pluralize(count)} to review", :review)
    else
      task_for(:review, :done, "All reviewed", :review_none)
    end
  end

  def build_shift_task
    panel = shift_panel
    if @entry_to_confirm
      status = if @split
                 "Confirm #{@entry_to_confirm.position.title}"
               else
                 "Confirm #{hour_minute_words(@entry_to_confirm.duration)}"
               end
      task_for(:shift, :open, status, panel)
    elsif @started || @split
      task_for(:shift, :done, "#{@on_duty_entry.position.title} started at #{clock_time(@on_duty_entry.on_duty)}", panel)
    elsif @on_duty_entry
      task_for(:shift, :open, "On #{@on_duty_entry.position.title}, #{hour_minute_words(@on_duty_entry.duration)}", panel)
    elsif @shift_slot && can_start?
      task_for(:shift, :open, "#{@shift_slot.position_title} starts at #{slot_clock_time(@shift_slot)}", panel)
    elsif @ended_entry
      task_for(:shift, :done, "#{@ended_entry.position.title}, #{hour_minute_words(@ended_entry.duration)}", panel)
    elsif !@person.on_site
      task_for(:shift, :none, "Off site", panel)
    elsif leaving?
      task_for(:shift, :none, "Not on duty", panel)
    elsif !@person.can_work? || @start_block == :hat_rack
      task_for(:shift, :none, "May not check in", panel)
    elsif @start_block == :no_positions
      task_for(:shift, :none, "No positions to check in to", panel)
    else
      task_for(:shift, :open, "Ask which position", panel)
    end
  end

  def shift_panel
    if @entry_to_confirm && !bypass_confirm_panel?
      :confirm
    elsif @on_duty_entry
      :on_duty
    elsif @shift_slot && @person.can_work? && @start_block != :hat_rack
      :start
    elsif @ended_entry
      :ended
    elsif !@person.can_work? || @start_block == :hat_rack
      :not_allowed
    else
      :start_pick
    end
  end

  def bypass_confirm_panel?
    @form == "current" ||
      (@form == "split" && @on_duty_entry.present?) ||
      (@form == "position" && @on_duty_entry.nil?)
  end

  def build_gear_task
    if @assets_to_collect.any?
      status = if @assets_to_collect.size == 1
                 "Collect #{asset_label(@assets_to_collect.first.asset)}"
               else
                 "Collect #{@assets_to_collect.size} items"
               end
      task_for(:gear, :open, status, :collect)
    elsif @needed_radios && burn_perimeter?
      task_for(:gear, :none, "May not need a radio", :gear_out)
    elsif @needed_radios && said?("no_radio")
      task_for(:gear, :done, "No radio needed", :gear_out)
    elsif @radios_to_give
      status = if @event_info&.signed_radio_checkout_agreement
                 kind_word = @radios_to_give.kind == :event ? "event radio" : "shift radio"
                 count = @radios_to_give.count
                 "Give #{count} #{kind_word.pluralize(count)}"
               else
                 "Agreement not signed"
               end
      task_for(:gear, :open, status, :give)
    elsif @split && held_radios.any?
      status = if held_radios.size == 1
                 "#{@person.callsign} keeps radio #{held_radios.first.asset.barcode}"
               else
                 "#{@person.callsign} keeps #{held_radios.size} radios"
               end
      task_for(:gear, :none, status, :gear_out)
    elsif ask_radio?
      task_for(:gear, :open, "Ask about a radio", :ask_radio)
    elsif @assets.any?
      status = if @assets.size == 1
                 "#{asset_label(@assets.first.asset, capitalized: true)} out"
               else
                 "#{@assets.size} items out"
               end
      task_for(:gear, :done, status, :gear_out)
    elsif @ended_entry || leaving?
      task_for(:gear, :done, "Everything returned", :gear_out)
    else
      task_for(:gear, :none, "Nothing out", :gear_out)
    end
  end

  def build_pogs_task
    if @on_duty_entry || (@ended_entry.nil? && !leaving?)
      task_for(:pogs, :later, "At the end of the shift", :pogs_later)
    elsif @ended_entry.nil?
      task_for(:pogs, :none, "No shift just ended", :no_pog)
    elsif @own_meals
      task_for(:pogs, :none, @own_meals.status, :no_pog)
    elsif @has_meal_pass
      task_for(:pogs, :none, "No pog: has a meal pass", :meal_pass)
    elsif @pogs_due.positive? && !said?("no_pog")
      task_for(:pogs, :open, "Give #{@pogs_due} #{"meal pog".pluralize(@pogs_due)}", :pog)
    elsif @given_meal_pogs.positive?
      task_for(:pogs, :done, "#{@given_meal_pogs} #{"meal pog".pluralize(@given_meal_pogs)} given", :pog)
    elsif @pogs_due.positive? && said?("no_pog")
      task_for(:pogs, :done, "No pog needed", :no_pog)
    else
      task_for(:pogs, :none, "No pog: #{hour_minute_words(@shift_seconds)}", :no_pog)
    end
  end

  def build_site_task
    if !@person.on_site
      task_for(:site, :done, "Marked off site", :off_site)
    elsif leaving? && @outstanding.any?
      count = @outstanding.size
      task_for(:site, :open, "#{count} #{"item".pluralize(count)} to clear first", :leaving)
    elsif leaving?
      task_for(:site, :open, "Ready to mark off site", :ready)
    elsif said?("coming_back")
      task_for(:site, :done, "Coming back", :back)
    elsif more_sign_ups?
      task_for(:site, :later, "Has more sign-ups", :site_later)
    elsif @ended_entry
      task_for(:site, :open, "Ask if done for the year", :ask_done)
    else
      task_for(:site, :later, "No more sign-ups", :site_later)
    end
  end

  # --- Outstanding items, stage selection, duty bar ------------------------

  def build_outstanding
    items = []
    if @undelivered_count.positive?
      items << [:messages, "#{@undelivered_count} #{"message".pluralize(@undelivered_count)} to deliver"]
    end

    unreviewed = @entries_to_review.size + (@entry_to_confirm ? 1 : 0)
    if unreviewed.positive?
      key = @entries_to_review.any? ? :review : :shift
      items << [key, "#{unreviewed} #{"timesheet entry".pluralize(unreviewed)} to review"]
    end

    if @on_duty_entry
      items << [:shift, "On duty with #{@on_duty_entry.position.title}"]
    end

    if @assets.any?
      text = if @assets.size == 1
               "#{asset_label(@assets.first.asset, capitalized: true)} to collect"
             else
               "#{@assets.size} items to collect"
             end
      items << [:gear, text]
    end

    items
  end

  def select_stage
    key = @task || (opening_key unless @from)
    return find_task(key) if key

    unless @person.on_site
      if @from
        remaining = @tasks[TASK_KEYS.index(@from)...TASK_KEYS.index(:site)]
        return remaining.find { |task| stops_panel?(task) } || find_task(:site)
      end
      return find_task(:site)
    end

    fallback = @from == :shift && just_started_shift? ? :gear : (@from || :site)
    ordered_from(@from || :messages).find { |task| stops_panel?(task) } || find_task(fallback)
  end

  # Where a plain visit (no task or from in the address) opens, ahead of the
  # usual order. A shift that just ended is reviewed on the Shift panel; one that
  # just started opens on the radio, not on End Shift.
  def opening_key
    return :review if @entries_to_review.any?
    return :shift if @entry_to_confirm
    return :gear if just_started_shift?

    :shift if @on_duty_entry
  end

  def select_next_key
    return nil unless @person.on_site

    ordered_from(@stage.key).find { |task| task.state == :open }&.key
  end

  def stops_panel?(task)
    task.state == :open || (task.key == :pogs && meal_pass_stop?)
  end

  def meal_pass_stop?
    @ended_entry.present? && @own_meals.nil? && @has_meal_pass && @pogs_owed.positive? && !said?("no_pog")
  end

  def build_duty
    return ["Off Site", nil] unless @person.on_site

    if @on_duty_entry
      detail = if @started || @split
                 "Since #{clock_time(@on_duty_entry.on_duty)}"
               else
                 "Since #{clock_time(@on_duty_entry.on_duty)} · #{hour_minute_words(@on_duty_entry.duration)}"
               end
      ["On Duty: #{@on_duty_entry.position.title}", detail]
    elsif @ended_entry
      [
        "Off Duty",
        "#{@ended_entry.position.title} ended at #{clock_time(@ended_entry.off_duty)} · " \
        "#{hour_minute_words(@ended_entry.duration)}"
      ]
    elsif (next_slot = @remaining_slots.first)
      ["Off Duty", format_next_sign_up(next_slot)]
    else
      ["Off Duty", "No more sign-ups"]
    end
  end

  # --- Gear calculations ---------------------------------------------------

  def compute_assets_to_collect
    return @assets.dup if leaving?
    return over_allowance_event_radios if @started || @split

    if @ended_entry
      @assets.select { |row| row.asset.shift_only } + over_allowance_event_radios
    elsif @on_duty_entry
      @assets.select { |row| row.asset.shift_only && !recently_checked_out?(row) } + over_allowance_event_radios
    else
      # Off duty with no ended entry: an old shift radio never came back.
      @assets.select { |row| shift_radio?(row) && !recently_checked_out?(row) } + over_allowance_event_radios
    end
  end

  def recently_checked_out?(row)
    row.checked_out >= ShiftManage::RESIGNIN_WINDOW.ago(Current.time)
  end

  def over_allowance_event_radios
    excess = @radio_accounting.collect_at_shift_end
    return [] unless excess.positive?

    @assets
      .select { |row| event_radio?(row) && !granted_radio?(row) }
      .sort_by { |row| [row.checked_out, row.id.to_i] }
      .last(excess)
  end

  def compute_needed_radios
    return nil if leaving?
    return nil unless @assets_to_collect.empty? && starting_or_about_to_start?

    if @event_radio_count.positive?
      return nil if @radio_accounting.granted_radios.positive?

      count = @event_radio_count - @radio_accounting.event_radios
      count.positive? ? RadiosToGive.new(count:, kind: :event) : nil
    else
      base = (@radio_accounting.event_radios.zero? && @radio_accounting.granted_radios.zero?) ? 1 : 0
      count = base + @shift_radio_count - @radio_accounting.shift_radios
      count.positive? ? RadiosToGive.new(count:, kind: :shift) : nil
    end
  end

  def can_start? = may_start? && !leaving?

  def starting_or_about_to_start?
    @started || @split || (@on_duty_entry.nil? && @ended_entry.nil? && can_start?)
  end

  # --- Small helpers -------------------------------------------------------

  def build_ended_shift_chain
    chain = []
    entry = @ended_entry
    while entry && !chain.include?(entry)
      chain << entry
      entry = entry.previous_timesheet_id && @timesheets_by_id[entry.previous_timesheet_id]
    end
    chain
  end

  def ask_radio?
    @ended_entry.present? &&
      @ended_entry.position_id != Position::BURN_PERIMETER &&
      @assets_to_collect.empty? &&
      held_radios.empty? &&
      !returned_radio_for_ended_shift? &&
      !said?("no_radio")
  end

  def returned_radio_for_ended_shift?
    shift_start = @ended_shift_chain.filter_map(&:on_duty).min
    return false unless shift_start

    @returned_assets.any? { |row| radio?(row) && row.checked_in && row.checked_in >= shift_start }
  end

  def held_radios
    @held_radios ||= @assets.select { |row| radio?(row) }
  end

  def radio?(row) = row.asset.type == Asset::TYPE_RADIO

  def shift_radio?(row) = radio?(row) && row.asset.shift_only

  def event_radio?(row) = radio?(row) && !row.asset.shift_only

  def task_for(key, state, status, panel)
    title, icon = TASKS.fetch(key)
    Task.new(key:, title:, icon:, state:, status:, panel:)
  end

  def find_task(key) = @tasks.find { |task| task.key == key }

  def ordered_from(start_key) = @tasks.rotate(TASK_KEYS.index(start_key))

  def said?(token) = @said.include?(token)

  def parse_task_key(value)
    value.to_sym if (value.is_a?(String) || value.is_a?(Symbol)) && TASK_KEYS.include?(value.to_sym)
  end

  def clock_time(time) = time.strftime(DateTimeHelper::HOUR_MINS)

  def slot_time(slot) = parse_time_in_zone(slot.slot_begins, slot.slot_timezone)

  def slot_clock_time(slot) = slot_time(slot).strftime(DateTimeHelper::HOUR_MINS)

  def format_next_sign_up(slot)
    time = slot_time(slot)
    today = Current.time.in_time_zone(time.time_zone).to_date
    when_text = case time.to_date
                when today
                  "today at #{time.strftime(DateTimeHelper::HOUR_MINS)}"
                when today + 1.day
                  "tomorrow at #{time.strftime(DateTimeHelper::HOUR_MINS)}"
                else
                  time.strftime(DateTimeHelper::MONTH_DAY_TIME)
                end
    "Next sign-up: #{slot.position_title}, #{when_text}"
  end
end
