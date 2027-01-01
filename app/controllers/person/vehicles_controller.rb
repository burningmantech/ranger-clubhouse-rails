# frozen_string_literal: true

# Manage a person's vehicle authorizations, dashboard-step mutes, vehicle
# agreements, and blacklist status for a given year.
class Person::VehiclesController < ApplicationController
  layout "person"

  include PersonConcern

  before_action :setup_year

  # Admin only: Clubhouse 2 offered these flags and agreements to Admin alone (its
  # event-info page; PersonFilter's RANGER_ADMIN_FIELDS for the blacklist), and its
  # Vehicle Management role only reads vehicles.
  authorize_ability :manage_vehicles,
                    only: %i[update_authorization update_muted_steps update_blacklist],
                    deny_to: :vehicles_deny_path,
                    message: "Admin permission required to update vehicle records."

  require_current_year_for only: %i[update_authorization update_muted_steps],
                           deny_to: :vehicles_deny_path,
                           message: "Vehicle authorizations may only be changed for the current year."

  def index
    load_index_data
  end

  def update_authorization
    entries = authorization_params.to_h
    return head :bad_request unless entries.size == 1

    type, value = entries.first
    return head :bad_request unless value.in?(%w[0 1])

    if value == "1"
      VehicleEligibility.authorize(person_id: @person.id, year: @year, type:,
                                   authorized_by_id: Current.person&.id)
      redirect_index(success: "Authorization added.")
    else
      VehicleEligibility.revoke(person_id: @person.id, year: @year, type:)
      redirect_index(success: "Authorization deleted.")
    end
  end

  def update_muted_steps
    @person_event = PersonEvent.first_or_new_for_person_year(@person.id, @year)
    if @person_event.update(muted_steps_params)
      redirect_index(success: "Dashboard steps saved.")
    else
      render_index(status: :unprocessable_entity)
    end
  end

  def update_blacklist
    if @person.update_fields(blacklist_params)
      redirect_index(success: "Vehicle blacklist updated.")
    else
      render_index(status: :unprocessable_entity)
    end
  end

  private

  def load_index_data
    @years = person_event_years
    @is_current_year = (@year == Current.year)
    @person_event ||= PersonEvent.first_or_new_for_person_year(@person.id, @year)
    @can_edit = @is_current_year && can?(:manage_vehicles)
    @can_admin = can?(:manage_vehicles)

    @authorization_cards = PersonAuthorizationsPresenter.cards_for(@person.id, @year)

    @motorpool_signature, @personal_vehicle_signature =
      PersonAgreement.where(person_id: @person.id, year: @year).includes(:signed_by).index_by(&:agreement_tag)
                     .values_at(Document::MOTORPOOL_POLICY_TAG, Document::PERSONAL_VEHICLE_AGREEMENT_TAG)
  end

  def authorization_params
    params.expect(authorizations: [*PersonAuthorization::TYPES])
  end

  def muted_steps_params
    params.expect(person_event: [:ignore_mvr, :ignore_pvr])
  end

  def blacklist_params
    params.expect(person: [:vehicle_blacklisted])
  end

  def vehicles_deny_path
    person_vehicles_path(@person, year: @year)
  end

  def redirect_index(**flash_hash)
    redirect_to person_vehicles_path(@person, year: @year), **flash_hash
  end

  def render_index(status:)
    load_index_data
    render :index, status:
  end
end
