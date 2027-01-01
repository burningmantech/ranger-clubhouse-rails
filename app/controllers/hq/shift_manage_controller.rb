# frozen_string_literal: true

# HQ Window shift page — /hq/:person_id/shift-manage.
#
# Uses the Task Rail layout (HqShiftDesk): all six tasks stay on the left and
# one stage on the right shows the current task. Every action
# redirects back to this page with `from` (and `said` kept from the referer,
# dropped after a shift start) so Turbo morphs the page in place.
#
# Shift check in/out comes from ShiftManageConcern and barcode checkout/check-in
# from AssetManagementConcern. This controller adds message delivery, timesheet
# verification, inline/modal corrections, missing requests, pogs, and mark off site.
class Hq::ShiftManageController < ApplicationController
  include HqConcern
  include ShiftManageConcern
  include AssetManagementConcern

  # The other actions redirect back to index or answer a modal stream, and read no
  # shell data, so they skip the shell index loads again. These keep it: index and
  # submit_correction's 422 draw the page, deliver_message's 403 draws the shell,
  # and the pog actions read @event_info and @event_periods (pog_issue_warnings,
  # current_period_has_meal_pass?).
  skip_before_action :load_hq_shell,
                     except: %i[index submit_correction deliver_message new_pog create_pog]

  PANEL_FORMS = {
    "position" => %i[start start_pick ended],
    "split" => %i[on_duty],
    "correction" => %i[confirm],
    "started" => %i[confirm],
    "position_wrong" => %i[confirm],
    "scan" => %i[collect ask_radio],
    "pogs" => %i[pog meal_pass no_pog pogs_later]
  }.freeze

  SHIFT_NOTICE_PANELS = %i[start start_pick on_duty confirm ended].freeze

  ACTION_FROM = {
    "deliver_message" => "messages",
    "create_missing_request" => "review",
    "verify_timesheet" => "review",
    "unverify_timesheet" => "review",
    "submit_correction" => "review",
    "start_shift" => "shift",
    "end_shift" => "shift",
    "resignin" => "shift",
    "update_position" => "shift",
    "split_shift" => "shift",
    "delete_mistake" => "shift",
    "asset_checkout" => "gear",
    "asset_check_in" => "gear",
    "asset_update_attachment" => "gear",
    "new_pog" => "pogs",
    "create_pog" => "pogs",
    "edit_pog" => "pogs",
    "cancel_pog_form" => "pogs",
    "update_pog" => "pogs",
    "mark_off_site" => "site"
  }.freeze

  STARTED_AT_FORMAT = /\A([01]?\d|2[0-3]):([0-5]\d)(?::[0-5]\d)?\z/

  def index
    @done = flash[:success]
    flash.delete(:success)
    load_desk_page
  end

  # --- Messages ------------------------------------------------------------

  def deliver_message
    if @person.is_applicant?
      return render template: "hq/messages/applicant", formats: :html, status: :forbidden
    end

    message = PersonMessage.includes(:members, :replies).find_by(id: params[:message_id])
    return redirect_to shift_return_path, error: "Message not found." unless message
    return redirect_to shift_return_path, error: "Invalid message id." unless message.participant?(@person.id)
    return redirect_to shift_return_path, error: "Message not thread top." if message.reply_to_id

    through = Integer(params.expect(:shown_through), 10, exception: false)
    return head :bad_request unless through

    unless message.deliverable?(@person.id, through:)
      return redirect_to shift_return_path, warning: "There is nothing to deliver in this conversation."
    end

    message.mark_thread_delivered!(@person.id, by: current_user, through:)
    redirect_to shift_return_path, success: "Message marked as delivered."
  end

  # --- Timesheet verification ----------------------------------------------

  def verify_timesheet
    entry = locate_review_entry
    return unless entry

    # Model audit callbacks stamp verified_at/verified_person and write the
    # TimesheetLog VERIFY row — no audit code here.
    entry.review_status = Timesheet::STATUS_VERIFIED
    entry.save(validate: false)
    redirect_to shift_return_path(from: review_return_from(entry, confirmed: true)),
                success: "Timesheet entry verified."
  end

  def unverify_timesheet
    entry = locate_review_entry
    return unless entry

    entry.review_status = Timesheet::STATUS_UNVERIFIED
    entry.save(validate: false)
    redirect_to shift_return_path(from: review_return_from(entry)),
                success: "Timesheet entry un-verified."
  end

  def correction_form
    entry = locate_review_entry
    return unless entry

    build_desired_position_options(entry)
    render_hq_modal("correction_modal",
                    { entry:, desired_position_options: @desired_position_options })
  end

  def submit_correction
    entry = locate_review_entry
    return unless entry

    panel_form = params[:panel_form].presence
    entry.review_status = Timesheet::STATUS_PENDING

    valid_inline = assign_correction_attributes(entry, panel_form)
    if valid_inline && entry.save
      TimesheetManagement.unconfirm_timesheet(entry, "correction submitted")
      # additional_notes is a pseudo field consumed by the save's note
      # recording; it is not cleared by the save itself.
      entry.additional_notes = nil
      redirect_to shift_return_path(from: review_return_from(entry, confirmed: true)),
                  success: "Correction request submitted."
    elsif panel_form.in?(%w[started position_wrong])
      load_desk_page(task: :shift, panel_form:, said: referer_said,
                     correction_entry: entry, started_at: params[:started_at])
      if @panel_form == panel_form && @desk.entry_to_confirm&.id == entry.id
        render :index, status: :unprocessable_entity
      else
        redirect_to shift_return_path(from: review_return_from(entry)),
                    error: entry.errors.full_messages.join(" ")
      end
    else
      build_desired_position_options(entry)
      render_hq_modal("correction_modal",
                      { entry:, desired_position_options: @desired_position_options },
                      status: :unprocessable_entity)
    end
  end

  # --- Missing timesheet request -------------------------------------------

  def new_missing_request
    build_missing_position_options
    entry = TimesheetMissing.new(position_id: @missing_position_options.first&.last)
    render_hq_modal("missing_request_modal",
                    { entry:, position_options: @missing_position_options })
  end

  def create_missing_request
    entry = TimesheetMissing.new(missing_request_params)
    entry.person_id = @person.id
    entry.create_person_id = current_user.id
    entry.review_status = TimesheetMissing::STATUS_PENDING

    if entry.save
      redirect_to shift_return_path,
                  success: "Missing timesheet request submitted."
    else
      build_missing_position_options
      render_hq_modal("missing_request_modal",
                      { entry:, position_options: @missing_position_options },
                      status: :unprocessable_entity)
    end
  end

  # --- Meals & Showers -----------------------------------------------------

  def new_pog
    type = params[:pog].to_s
    unless PersonPog::POGS.include?(type) && pog_type_available?(type)
      return redirect_to shift_return_path,
                         error: "That pog type is not available right now. " \
                                "Reload the page and pick a pog button again."
    end

    render_hq_modal("pog_issue_modal",
                    { pog: PersonPog.new(pog: type),
                      warnings: pog_issue_warnings(type),
                      shift_entry: pog_shift_entry })
  end

  def create_pog
    return create_due_meal_pog if params[:due] == "1"

    type = scoped_params(:person_pog, :pog)[:pog].to_s
    unless PersonPog::POGS.include?(type) && pog_type_available?(type)
      return redirect_to shift_return_path,
                         error: "That pog type is not available right now. " \
                                "Reload the page and pick a pog button again."
    end

    pog = PersonPog.new(create_pog_params.merge(person_id: @person.id,
                                                issued_by_id: current_user.id,
                                                status: PersonPog::STATUS_ISSUED))
    if pog.save
      redirect_to shift_return_path, success: "#{pog.pog_label} recorded."
    else
      render_hq_modal("pog_issue_modal",
                      { pog:, warnings: pog_issue_warnings(type),
                        shift_entry: pog_shift_entry },
                      status: :unprocessable_entity)
    end
  end

  def edit_pog
    pog = locate_pog
    return unless pog

    render_hq_modal("pog_edit_modal", { pog: })
  end

  def cancel_pog_form
    pog = locate_pog
    return unless pog

    render_hq_modal("pog_cancel_modal", { pog: })
  end

  # Handles the three mutations on an existing pog, selected by pog_op:
  # "note" (update the note), "redeem" (half-meal -> full meal), and
  # "cancel" (mark accidentally issued; reason required).
  def update_pog
    pog = locate_pog
    return unless pog

    case params[:pog_op]
    when "redeem"
      redeem_pog(pog)
    when "cancel"
      cancel_pog(pog)
    else
      update_pog_note(pog)
    end
  end

  # --- Mark off site --------------------------------------------------------

  # Explicit set (not a toggle) so a double submit can never flip the person
  # back on site. Same validate-free save as PersonController#toggle_onsite.
  def mark_off_site
    @person.on_site = false
    @person.save(validate: false)
    redirect_to shift_return_path,
                success: "#{@person.callsign} is now marked off site."
  end

  private

  # --- ShiftManageConcern contract -----------------------------------------

  def shift_person = @person

  def shift_self_serve? = false

  def shift_return_path(from: ACTION_FROM[action_name])
    hq_shift_manage_path(@person, **{ from:, said: referer_said }.compact)
  end

  def shift_started_path
    said = if action_name == "resignin"
             tokens = ["resumed"]
             tokens << "no_radio" if HqShiftDesk.parse_said(referer_query["said"]).include?("no_radio")
             tokens.join(",")
           end
    hq_shift_manage_path(@person, **{ from: "shift", said: }.compact)
  end

  def shift_start_path(**query) = hq_shift_manage_shift_start_path(@person, **query)

  def shift_end_path(**query) = hq_shift_manage_shift_end_path(@person, **query)

  def shift_resignin_path(**query) = hq_shift_manage_shift_resignin_path(@person, **query)

  def shift_correct_position_path(**query) = hq_shift_manage_shift_position_path(@person, **query)

  def shift_split_path(**query) = hq_shift_manage_shift_split_path(@person, **query)

  def shift_delete_mistake_path(**query) = hq_shift_manage_shift_entry_path(@person, **query)

  # --- AssetManagementConcern contract -------------------------------------

  def assets_person = @person

  def assets_return_path
    if action_name == "asset_check_in" && Timesheet.find_person_on_duty(@person.id).nil?
      shift_return_path
    else
      hq_shift_manage_path(@person, **{ task: "gear", form: referer_scan_form, said: referer_said }.compact)
    end
  end

  def pogs_history_return_path
    hq_shift_manage_path(@person, **{ task: "pogs", form: "pogs", said: referer_said }.compact)
  end

  def assets_checkout_path = hq_shift_manage_assets_path(@person)

  def assets_check_in_path(person_asset)
    hq_shift_manage_asset_check_in_path(@person, person_asset)
  end

  def assets_change_attachment_path(person_asset)
    hq_shift_manage_asset_change_attachment_path(@person, person_asset)
  end

  def assets_update_attachment_path(person_asset)
    hq_shift_manage_asset_update_attachment_path(@person, person_asset)
  end

  # --- Page data & desk -----------------------------------------------------

  def load_desk_page(task: params[:task], panel_form: params[:form], said: params[:said],
                     correction_entry: nil, started_at: nil)
    load_desk_state
    @desk = build_desk(task:, from: params[:from], said:, form: panel_form,
                       start_block: shift_start_block)
    @panel_form = resolve_panel_form(panel_form)
    @correction_entry = correction_entry
    @started_at = started_at

    if @desk.stage.panel == :messages
      @undelivered_threads = PersonMessage.retrieve_for_person(@person.id, PersonMessage::FOLDER_UNDELIVERED)
    end
    if @panel_form == "position_wrong"
      @correction_position_options = person_position_options
    end
    if SHIFT_NOTICE_PANELS.include?(@desk.stage.panel) || @panel_form == "position"
      @is_shiny_penny = @person.status == Person::ACTIVE &&
                        @timesheets.any? { |entry| entry.position_id == Position::ALPHA }
      @recommend_burn_weekend = BurnWeekendShiftRecommendation.recommend?(@person)
    end
  end

  def load_desk_state
    load_shift_manage_state
    @upcoming_slots ||= Scheduling::Query.retrieve_starting_slots_for_person(@person.id)
    load_timesheets
    load_assets
    load_pogs
    @ended_entry = @recent_entry
  end

  def build_desk(task: nil, from: nil, said: nil, form: nil, start_block: nil,
                 on_duty_entry: @on_duty_entry, ended_entry: @ended_entry)
    HqShiftDesk.new(
      person: @person,
      on_duty_entry:,
      ended_entry:,
      timesheets: @timesheets,
      slots: @upcoming_slots,
      undelivered_count: @undelivered_message_count,
      event_info: @event_info,
      has_meal_pass: current_period_has_meal_pass?,
      assets: @assets_checked_out,
      returned_assets: @assets_returned,
      pogs: @pogs,
      task:,
      from:,
      said:,
      form:,
      start_block:
    )
  end

  # shift_positions costs a query per position, so read it last.
  def shift_start_block
    return :hat_rack if @person.pnv? && !@viewer_is_mentor
    return nil if @on_duty_entry || @ended_entry || !@person.on_site || !@person.can_work?

    excluded = @timesheets.filter_map(&:slot_id)
    return nil if @upcoming_slots&.imminent.to_a.any? { |slot| !excluded.include?(slot.slot_id) }

    :no_positions if shift_positions.empty?
  end

  def resolve_panel_form(raw)
    form = raw.is_a?(String) ? raw : nil
    return nil unless PANEL_FORMS[form]&.include?(@desk.stage.panel)
    return nil if form == "position" && !@desk.may_start?
    return nil if form == "split" && !@person.can_work?

    form
  end

  def referer_query
    return {} if request.referer.blank?

    uri = URI.parse(request.referer)
    return {} unless same_origin_referer?(uri) && uri.path == hq_shift_manage_path(@person)

    Rack::Utils.parse_nested_query(uri.query.to_s)
  rescue URI::InvalidURIError, Rack::BadRequest, ArgumentError
    {}
  end

  def referer_said
    HqShiftDesk.parse_said(referer_query["said"]).to_a.join(",").presence
  end

  def referer_scan_form
    referer_query["form"] == "scan" ? "scan" : nil
  end

  def same_origin_referer?(uri)
    return true if uri.host.nil?

    uri.scheme == request.scheme && uri.host == request.host && uri.port == request.port
  end

  def load_timesheets
    @timesheets = Timesheet.find_for_query(person_id: @person.id, year: Current.year,
                                           check_times: true)
  end

  def load_assets
    all_assets = PersonAsset.find_for_query(person_id: @person.id, year: Current.year)
    @assets_checked_out, @assets_returned = all_assets.partition { |row| row.checked_in.nil? }
    @attachments = AssetAttachment.find_all
    @checkout_form = AssetCheckoutForm.new
  end

  def load_pogs
    @pogs = PersonPog.find_for_query(person_id: @person.id, year: Current.year).to_a
    @half_pog_enabled = half_pog_enabled?
  end

  def half_pog_enabled? = Setting.get_value(Setting::MEAL_HALF_POG_ENABLED)

  def pog_shift_entry
    on_duty = Timesheet.find_person_on_duty(@person.id)
    if on_duty && (!ShiftManage.just_started?(on_duty) || on_duty.previous_timesheet_id.present?)
      return on_duty
    end

    ShiftManage.recently_signed_off_entry(@person)
  end

  def current_period_has_meal_pass?
    period = @event_periods[@event_info&.event_period&.to_sym]
    period.present? && period[:has_pass]
  end

  # --- Verification & corrections ------------------------------------------

  def locate_review_entry
    # Current year only, like the rest of the HQ window: past years are the Timesheet Manager's.
    entry = Timesheet.includes(:position, :slot).where(person_id: @person.id)
                     .where_year("timesheet.on_duty", Current.year)
                     .find_by(id: params[:timesheet_id])

    if entry.nil?
      redirect_to shift_return_path,
                  error: "That timesheet entry no longer exists. Reload the page and try again."
      return nil
    end

    if entry.off_duty.blank?
      redirect_to shift_return_path,
                  error: "You cannot review this shift yet. End the shift first, then review it."
      return nil
    end

    entry
  end

  def review_return_from(entry, confirmed: false)
    return "review" unless confirm_entry?(entry)

    confirmed ? "gear" : "shift"
  end

  def confirm_entry?(entry)
    on_duty = Timesheet.find_person_on_duty(@person.id)
    if on_duty
      ShiftManage.just_started?(on_duty) && on_duty.previous_timesheet_id == entry.id
    else
      ShiftManage.recently_signed_off_entry(@person)&.id == entry.id
    end
  end

  def assign_correction_attributes(entry, panel_form)
    case panel_form
    when "started"
      entry.assign_attributes(inline_correction_params)
      parsed = parse_started_at(entry, params[:started_at])
      if parsed
        entry.desired_on_duty = parsed
        true
      else
        entry.valid?
        entry.errors.add(:desired_on_duty,
                         "Started At must be a 24-hour time, no more than 12 hours before the recorded start.")
        false
      end
    when "position_wrong"
      entry.assign_attributes(inline_correction_params)
      if entry.desired_position_id.present? && entry.desired_position_id != entry.position_id
        true
      else
        entry.valid?
        entry.errors.add(:desired_position_id, "Choose a different position for this shift.")
        false
      end
    else
      entry.assign_attributes(correction_params)
      true
    end
  end

  def parse_started_at(entry, raw_time)
    match = STARTED_AT_FORMAT.match(raw_time.to_s.strip)
    return nil unless match

    at = entry.on_duty.change(hour: match[1].to_i, min: match[2].to_i, sec: 0)
    at -= 1.day if at >= entry.on_duty
    return nil if at < ShiftManage::START_TIME_LOOKBACK.ago(entry.on_duty)

    at
  end

  def correction_params
    params.expect(timesheet: [:desired_position_id, :desired_on_duty, :desired_off_duty, :additional_notes])
  end

  def inline_correction_params
    params.expect(timesheet: [:desired_position_id, :additional_notes])
  end

  def missing_request_params
    params.expect(timesheet_missing: [:position_id, :on_duty, :off_duty, :partner, :additional_notes])
  end

  # --- Pog plumbing ---------------------------------------------------------

  def locate_pog
    pog = PersonPog.where(person_id: @person.id).where_year("person_pog.created_at", Current.year)
                   .find_by(id: params[:pog_id])

    if pog.nil?
      redirect_to shift_return_path,
                  error: "That pog record no longer exists. Reload the page and try again."
      return nil
    end

    if pog.status == PersonPog::STATUS_CANCELLED
      redirect_to shift_return_path, error: "This pog is already cancelled, so you cannot change it."
      return nil
    end

    pog
  end

  # Reads the setting directly rather than @half_pog_enabled: the pog actions
  # do not run load_pogs, so the ivar is nil there.
  def pog_type_available?(type)
    type != PersonPog::POG_HALF_MEAL || half_pog_enabled?
  end

  # Issue-modal warnings (upstream setupToIssue), computed from the shell's
  # event info.
  def pog_issue_warnings(type)
    warnings = []
    callsign = @person.callsign

    case type
    when PersonPog::POG_MEAL, PersonPog::POG_HALF_MEAL
      if current_period_has_meal_pass?
        warnings << "#{callsign} has a BMID Meal Pass for the current event period. " \
                    "Do not issue a meal pog."
      end
    when PersonPog::POG_SHOWER
      if @event_info&.showers
        warnings << "#{callsign} already has a BMID with Wet Spot access. " \
                    "Do not issue a shower pog."
      end
    end

    if type == PersonPog::POG_HALF_MEAL
      warnings << "The Clubhouse tracks Half Meal Pogs digitally. Do not hand over a physical pog."
    end

    warnings
  end

  # timesheet_id links the pog to the just-ended shift entry (nullable);
  # PersonPog validates the entry belongs to the person.
  def create_pog_params
    params.expect(person_pog: [:pog, :notes, :timesheet_id])
  end

  def create_due_meal_pog
    recorded = false
    entry_id = Integer(params[:timesheet_id], 10, exception: false)
    if entry_id
      @person.with_lock do
        load_timesheets
        load_pogs
        entry = @timesheets.find { |row| row.id == entry_id && row.off_duty.present? }
        if entry
          desk = build_desk(on_duty_entry: nil, ended_entry: entry, said: referer_said)
          if desk.pogs_due.positive?
            PersonPog.create!(
              person_id: @person.id,
              issued_by_id: current_user.id,
              status: PersonPog::STATUS_ISSUED,
              pog: PersonPog::POG_MEAL,
              timesheet_id: entry.id
            )
            recorded = true
          end
        end
      end
    end

    if recorded
      redirect_to shift_return_path, success: "Meal Pog recorded."
    else
      redirect_to shift_return_path,
                  warning: "No more meal pogs are due for this shift. Nothing was recorded."
    end
  end

  def update_pog_note(pog)
    notes = scoped_params(:person_pog, :notes)[:notes].to_s
    if notes.blank?
      pog.errors.add(:notes, "Notes can't be blank. Add a note before saving.")
      return render_hq_modal("pog_edit_modal", { pog: }, status: :unprocessable_entity)
    end

    pog.update!(notes:)
    redirect_to pogs_history_return_path, success: "Pog note saved."
  end

  def redeem_pog(pog)
    unless pog.pog == PersonPog::POG_HALF_MEAL && pog.status == PersonPog::STATUS_ISSUED
      return redirect_to pogs_history_return_path,
                         error: "You can only redeem a 1/2 Meal Pog that is still issued. " \
                                "Reload the page to see this pog's current status."
    end

    pog.update!(status: PersonPog::STATUS_REDEEMED)
    redirect_to pogs_history_return_path, success: "#{pog.pog_label} redeemed."
  end

  # Cancellation REQUIRES a reason — marking a pog as accidentally issued
  # with no explanation is not allowed.
  def cancel_pog(pog)
    notes = scoped_params(:person_pog, :notes)[:notes].to_s
    if notes.blank?
      pog.errors.add(:notes, "Notes can't be blank. Say why you are cancelling this pog.")
      return render_hq_modal("pog_cancel_modal", { pog: }, status: :unprocessable_entity)
    end

    pog.update!(status: PersonPog::STATUS_CANCELLED, notes:)
    redirect_to pogs_history_return_path, success: "#{pog.pog_label} cancelled."
  end

  # update (not append) so a re-opened dialog replaces the previous one
  # instead of stacking.
  def render_hq_modal(partial, locals = {}, status: :ok)
    render turbo_stream: turbo_stream.update("modal",
                                             partial: "hq/shift_manage/#{partial}",
                                             locals:),
           status:
  end

  def build_desired_position_options(entry)
    @desired_position_options = [["#{entry.position.title} is correct", nil]] +
                                person_position_options
  end

  def build_missing_position_options
    options = person_position_options
    dirt_positions = [Position::DIRT, Position::DIRT_POST_EVENT, Position::DIRT_GREEN_DOT]
    dirt_shifts, other_shifts = options.partition { |opt| dirt_positions.include?(opt[1]) }
    @missing_position_options = dirt_shifts + other_shifts
  end

  def person_position_options
    PersonPosition.retrieve_all_for_person(@person, include_eligibility: true,
                                                    include_past_grants: true)
                  .map { |position| [position.title, position.id] }
  end
end
