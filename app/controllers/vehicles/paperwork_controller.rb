# frozen_string_literal: true

# Read-only audit of who may drive an org vehicle or bring a personal one,
# backed by person_authorization and person_agreement for the selected year.
class Vehicles::PaperworkController < ApplicationController
  include CsvExportConcern

  layout "vehicles"

  CSV_HEADERS = ["Callsign", "Status", "Vehicle Use Protocol", "Motor Vehicle Record Approved",
                 "Motor Vehicle Record Eligible", "Motor Vehicle Record Manual",
                 "Motor Vehicle Record Teams", "Motor Vehicle Record Granted Positions",
                 "Motor Vehicle Record Eligible Sign-Ups", "Personal Vehicle Agreement",
                 "Personal Vehicle Eligible", "Personal Vehicle Teams",
                 "Personal Vehicle Granted Positions", "Personal Vehicle Manual"].freeze

  # Same floor as the sibling registry: there is no vehicle data before 2019.
  self.year_floor = 2019

  authorize_ability :view_paperwork,
                    roles: [Role::EVENT_MANAGEMENT, Role::VEHICLE_INFO_UPDATE],
                    deny_to: :me_root_path,
                    message: "Event Management or Vehicle Info Update role required to view vehicle paperwork."

  before_action :setup_year

  def index
    @filters = filter_params
    @callsign = @filters[:callsign].to_s
    @result = VehiclePaperworkReport.for_year(@year, @filters)

    respond_to do |format|
      format.html
      format.csv { send_csv(csv_rows, filename: "#{@year}-vehicle-paperwork.csv") }
    end
  end

  helper_method :index_params

  private

  # Only the filters that are actually narrowing the list travel in a URL. The
  # "all" sentinel is present?, so it survives compact_blank; active_filters drops it.
  # :callsign is free text so it is re-added on plain presence.
  def filter_params
    permitted = params.permit(*VehiclePaperworkReport::FILTER_KEYS).to_h.symbolize_keys

    narrowing = UiComponents::FilterBarHelper.active_filters(permitted.except(:callsign))
    narrowing[:callsign] = permitted[:callsign].strip if permitted[:callsign].present?
    narrowing
  end

  def index_params
    @filters.merge(year: @year)
  end

  def csv_rows
    [CSV_HEADERS] + @result.rows.map { |row| csv_row(row) }
  end

  def csv_row(row)
    [row.callsign,
     row.status,
     csv_yes_no(row.signed_vup),
     csv_yes_no(row.record_approved),
     csv_yes_no(row.mvr_eligible?),
     csv_yes_no(row.mvr_manual),
     row.mvr_teams.join("\n"),
     row.mvr_positions.join("\n"),
     row.mvr_signups.map { |signup| csv_signup(signup) }.join("\n"),
     csv_yes_no(row.pvr_approved),
     csv_yes_no(row.pvr_eligible?),
     row.pvr_teams.join("\n"),
     row.pvr_positions.join("\n"),
     csv_yes_no(row.pvr_manual)]
  end

  # slot.begins is stored as local wall-clock, so print the digits as they are.
  def csv_signup(signup)
    return signup.position_title if signup.begins.nil?

    begins = signup.begins
    stamp = begins.respond_to?(:strftime) ? begins.strftime(DateTimeHelper::CSV_TIME) : begins.to_s

    "#{signup.position_title} #{stamp}"
  end
end
