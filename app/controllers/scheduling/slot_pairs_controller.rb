# frozen_string_literal: true

class Scheduling::SlotPairsController < ApplicationController
  include SlotPagesConcern

  layout "scheduling"

  authorize_role [Role::ADMIN, Role::EDIT_SLOTS],
                 message: "Admin or Edit Slots role required to manage slots."

  before_action :setup_year

  def new
    @form = Scheduling::SlotPairForm.new
  end

  def create
    @form = Scheduling::SlotPairForm.new(**pair_params)

    if @form.save
      redirect_to slot_position_path(@form.slot),
                  success: "#{@form.slot.position_title} and #{@form.partner.position_title} slots created."
    else
      render :new, status: :unprocessable_entity
    end
  end

  # Turbo Frame endpoint: re-renders the partner position select when the
  # training/mentee position changes, preselecting its default partner.
  def partner_options
    @form = Scheduling::SlotPairForm.new(slot: { position_id: params[:position_id].presence })
    @form.partner.position_id = @form.default_partner&.id

    render layout: false
  end

  private

  def pair_params
    params.expect(slot_pair: [
      slot: %i[position_id description timezone venue begins ends url max active],
      partner: %i[position_id begins ends url max active]
    ]).to_h.symbolize_keys
  end
end
