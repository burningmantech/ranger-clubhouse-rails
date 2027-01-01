# frozen_string_literal: true

class Scheduling::SlotBulkEditsController < ApplicationController
  include PositionLookupConcern
  include SlotPagesConcern

  layout "scheduling"

  authorize_role [Role::ADMIN, Role::EDIT_SLOTS],
                 message: "Admin or Edit Slots role required to manage slots."

  before_action :setup_year
  before_action :set_position
  before_action :load_slots

  def new
  end

  def create
    columns = column_params
    slots = @slots.select { |slot| @selected_ids.include?(slot.id) }

    if slots.empty?
      @refusal = "Select at least one slot to update."
      return render :new, status: :unprocessable_entity
    end

    if columns.empty?
      @refusal = "Fill in at least one field to apply."
      return render :new, status: :unprocessable_entity
    end

    begin
      Slot.transaction do
        slots.each { |slot| slot.update!(columns) }
        if columns.key?("position_id")
          VehicleEligibility.sync_slots(slots.map(&:id), authorized_by_id: Current.person&.id)
        end
      end
    rescue ActiveRecord::RecordInvalid => e
      @refusal =
        "Could not update slot ##{e.record.id}: #{e.record.errors.full_messages.join(" ")} No slots were changed."
      return render :new, status: :unprocessable_entity
    end

    redirect_to scheduling_slots_position_path(columns["position_id"] || @position.id, year: @year),
                success: "#{slots.size} #{"slot".pluralize(slots.size)} updated."
  end

  private

  # This page has no list of its own -- it edits the slots admin's shifts, so a
  # reader who cannot be shown a position belongs back there.
  def position_not_found_path
    scheduling_slots_path(year: @year)
  end

  def load_slots
    all_slots = Slot.for_year(@year)
                    .for_position(@position.id)
                    .ordered_by_begins
                    .to_a
    @total_count = all_slots.size
    @description_options, @date_options, @time_options, @datetime_options = Scheduling::SlotFilter.options(all_slots)
    @filter = filter_params
    @filtering = @filter.any?
    @slots = Scheduling::SlotFilter.apply(all_slots, @filter)
    @position_choices = Position.ordered_by_title.pluck(:title, :id)
    # Every shown slot is checked on first render; a re-render keeps the submitted selection.
    @selected_ids = request.post? ? IdList.parse(params[:slot_ids]) : nil
  end

  # Filter params live under filter[...] so they never collide with the
  # top-level fields applied to the selected slots.
  def filter_params
    scoped_params(:filter, :active, :description, :date, :time, :datetime).to_h.compact_blank
  end

  # The fields to apply to every selected slot; blank fields are skipped.
  def column_params
    columns = params.permit(:description, :max, :url, :venue).to_h.compact_blank
    columns["position_id"] = params[:new_position_id] if params[:new_position_id].present?
    columns
  end
end
