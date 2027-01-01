# frozen_string_literal: true

class Scheduling::SlotCopiesController < ApplicationController
  include SlotPagesConcern

  layout "scheduling"

  authorize_role [Role::ADMIN, Role::EDIT_SLOTS],
                 message: "Admin or Edit Slots role required to manage slots."

  before_action :setup_year
  before_action :load_copy_state

  def new
  end

  def create
    # The "Update Preview" submit re-renders the form with the submitted
    # deltas/selections applied; nothing is copied.
    return render :new, status: :unprocessable_entity if params[:preview]

    result = Scheduling::SlotCopier.copy(year: @year,
                                         ids: @selected_ids,
                                         delta: @delta,
                                         new_position_id: params[:new_position_id].presence,
                                         activate: params[:activate] == "1",
                                         overrides: override_params)

    if result.success?
      redirect_to scheduling_slots_path(year: @year),
                  success: copy_success_message(result)
    else
      @refusal = result.errors.join(" ")
      render :new, status: :unprocessable_entity
    end
  end

  private

  # Builds everything the copy form needs, for both the initial GET and POST
  # re-renders (preview refresh / errors) where the submitted values win.
  def load_copy_state
    @source_position_id = params[:position_id].presence
    all_slots = Scheduling::SlotCopier.copyable_slots(@year, position_id: @source_position_id).to_a
    @total_count = all_slots.size
    @description_options, @date_options, @time_options, @datetime_options = Scheduling::SlotFilter.options(all_slots)
    @filter = filter_params
    filtered = Scheduling::SlotFilter.apply(all_slots, @filter)
    @shown_count = filtered.size
    @filtering = @filter.any?
    @copy_groups = filtered.group_by(&:position)
                           .sort_by { |position, _slots| position.title }
    @to_year = [@year, current_year].max
    @from_labor_day = EventDate.first_monday_of_september(@year)
    @to_labor_day = EventDate.first_monday_of_september(@to_year)
    @labor_day_diff = Scheduling::SlotCopier.default_delta_days(@year, @to_year)
    @delta = {
      days: delta_param(:delta_days, @labor_day_diff),
      hours: delta_param(:delta_hours, 0),
      minutes: delta_param(:delta_minutes, 0)
    }
    @selected_ids = request.post? ? IdList.parse(params[:slot_ids]) : []
    @position_choices = Position.ordered_by_title.pluck(:title, :id)
  end

  def delta_param(key, default)
    params.key?(key) ? params[key].to_i : default
  end

  # Filter params live under filter[...] so they never collide with the
  # top-level description/max/url override fields on the copy form.
  def filter_params
    scoped_params(:filter, :description, :date, :time, :datetime).to_h.compact_blank
  end

  def copy_success_message(result)
    base = "#{result.slots.size} #{"slot".pluralize(result.slots.size)} copied."
    case result.unlinked_count
    when 0 then base
    when 1 then "#{base} 1 was copied without its mentor slot: set the Sign-Up Multiplier on its edit page."
    else "#{base} #{result.unlinked_count} were copied without their mentor slot: " \
         "set the Sign-Up Multiplier on each one's edit page."
    end
  end

  def override_params
    params.permit(:description, :max, :url).to_h.compact_blank
  end
end
