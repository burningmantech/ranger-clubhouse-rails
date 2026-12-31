# frozen_string_literal: true

# Computes the Task Rail steps and current selection for /me/tickets/lsd from
# an already-built TicketOverviewPresenter. Shares the TicketSteps interface.
class LsdSteps < TicketSteps
  STEPS = {
    items: ["Your LSD Items", "ticket"],
    delivery: ["Delivery", "truck-fast"]
  }.freeze

  KEYS = STEPS.keys.freeze

  private

  def build_list
    [build_items_step, build_delivery_step]
  end

  def using_lsd_items
    @using_lsd_items ||= @package.lsd_items.select(&:is_using?)
  end

  def build_items_step
    has_ticket = using_lsd_items.any? { |ad| ad.type == AccessDocument::LSD }
    has_vp = using_lsd_items.any? { |ad| ad.type == AccessDocument::VEHICLE_PASS_LSD }

    if has_ticket && has_vp
      step_for(:items, :done, "Ticket and Vehicle Pass")
    elsif has_ticket
      step_for(:items, :done, "Ticket Only")
    elsif has_vp
      step_for(:items, :done, "Vehicle Pass Only")
    elsif @package.lsd_finished_at.present?
      step_for(:items, :done, "None claimed")
    else
      step_for(:items, :needed, "Claim or leave")
    end
  end

  def build_delivery_step
    if using_lsd_items.empty?
      if @package.lsd_finished_at.present?
        step_for(:delivery, :none, "Nothing to deliver")
      else
        step_for(:delivery, :later, "After your items")
      end
    elsif using_lsd_items.any?(&:delivery_none?)
      step_for(:delivery, :needed, "Choose how")
    else
      first = using_lsd_items.first
      step_for(:delivery, :done, DELIVERY_LABELS.fetch(first.delivery_method, first.delivery_method_label))
    end
  end
end
