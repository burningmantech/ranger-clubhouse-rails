# frozen_string_literal: true

# Spigot Flow report: where a year's applicants stop in the intake pipeline, with
# week-by-week counts of the milestones they reached.
class Vc::SpigotFlowReportController < ApplicationController
  include CsvExportConcern

  layout "vc"

  authorize_role [Role::ADMIN, Role::VC_INTERFACE],
                 message: "Admin or Volunteer Coordinator role required to view the Spigot Flow report."

  # Export labels match the upstream Ember CSV, keyed by stage so the columns
  # can never drift out of order with SpigotFlowReport::STAGES.
  CSV_LABELS = {
    imported: "Imported",
    created: "Created",
    first_login: "First Login",
    photo_approved: "BMID Photo Approved",
    online_trained: "Online Trained",
    training_signups: "Sign Up For Training",
    training_passed: "Trained",
    dropped: "Dropped",
    alpha_signups: "Alpha Sign Up"
  }.freeze

  self.year_floor = 2010

  def index
    setup_year
    @years = EventYearSpan.years(year_floor, year_ceiling).reverse
    @days = SpigotFlowReport.execute(@year)
    @totals = SpigotFlowReport::STAGES.index_with { |stage| @days.sum { |day| day[stage]&.size.to_i } }

    respond_to do |format|
      format.html do
        @funnel = SpigotFlowFunnel.new(@days)
        @weeks = SpigotFlowReport.weeks(@days)
      end
      format.csv { send_csv(csv_rows, filename: "#{@year}-spigot-flow.csv") }
    end
  end

  private

  # Once July 1 passes, next year's applications begin arriving and are filed
  # under that year, so the report shows it too (ApplicationController#setup_year).
  def year_ceiling = IntakeCycle.year_for(Current.today)

  # Counts only, matching the upstream export — the CSV never includes callsigns.
  def csv_rows
    rows = [["Date", *SpigotFlowReport::STAGES.map { |stage| CSV_LABELS.fetch(stage) }]]
    @days.each do |day|
      date = day[:day] == SpigotFlowReport::PREVIOUS_YEAR_KEY ? "Prev. Year" : day[:day]
      rows << [date, *SpigotFlowReport::STAGES.map { |stage| day[stage]&.size }]
    end
    rows
  end
end
