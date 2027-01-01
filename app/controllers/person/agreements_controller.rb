# frozen_string_literal: true

# View the agreements a person has signed, and administratively correct the
# signature flags. Admins may check/uncheck for the current year only;
# Event Management gets a read-only view.
class Person::AgreementsController < ApplicationController
  layout "person"

  include PersonConcern

  before_action :setup_year

  authorize_ability :view_agreements,
                    roles: Role::AGREEMENT_VIEW_ROLES,
                    deny_to: :agreements_deny_path,
                    message: "Admin or Event Management role required to view agreements."

  authorize_ability :manage_agreements,
                    roles: [], admin: true,
                    only: %i[update],
                    deny_to: :agreements_index_path,
                    message: "Admin permission required to update agreements."

  require_current_year_for only: %i[update],
                           deny_to: :agreements_index_path,
                           message: "Agreements may only be changed for the current year."

  def index
    @years = person_event_years
    @can_admin = can?(:manage_agreements)
    @can_edit = @is_current_year && @can_admin
    @annual_agreements, @lifetime_agreements =
      Agreements.retrieve(@person, year: @year, include_hidden: @can_admin)
                .sort_by { |agreement| agreement.title.downcase }
                .partition { |agreement| agreement.term == Agreements::TERM_ANNUAL }
  end

  def update
    entries = agreement_params.to_h
    return head :bad_request unless entries.size == 1

    tag, value = entries.first
    return head :bad_request unless value.in?(%w[0 1])

    signed = (value == "1")
    Agreements.admin_set_signature(@person, tag, signed)

    redirect_to agreements_index_path, success: signed ? "Signature recorded." : "Signature deleted."
  end

  private

  def agreement_params
    params.expect(agreements: [*Agreements::DOCUMENTS.keys])
  end

  def agreements_deny_path
    person_path(@person)
  end

  def agreements_index_path
    person_agreements_path(@person, year: @year)
  end
end
