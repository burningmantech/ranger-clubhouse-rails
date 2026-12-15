# frozen_string_literal: true

# Ranger Leadership Ledger: cadre, delegation and Ops Team members by year,
# plus a deduplicated roster of everyone currently serving in the year.
class People::LeadershipLedgerController < ApplicationController
  include CallsignSuggestions
  include CsvExportConcern

  layout "people"

  authorize_role [Role::EVENT_MANAGEMENT, Role::EVENT_MANAGEMENT_ON_PLAYA],
                 message: "Event Management role required to access the Ranger Leadership Ledger."

  self.year_floor = LeadershipMember::FIRST_YEAR

  VALID_ROLES = (LeadershipMember::ROLES + [LeadershipLedger::FORMER]).freeze

  before_action :setup_year
  before_action :require_write_access, only: %i[new create form_parts suggest]
  before_action :require_admin_for_copy, only: %i[copy]
  before_action :set_member, only: %i[edit update destroy]

  helper_method :ledger_access

  def index
    @all_sections = LeadershipLedger.sections(@year)
    @filter_params = clean_filter_params
    @sections = LeadershipLedger.filter(@all_sections, @filter_params)

    respond_to do |format|
      format.html do
        @total_count = @all_sections.sum { |section| section.everyone.size }
        @shown_count = @sections.sum { |section| section.members.size }
        @years = (LeadershipLedger.years | [@year]).sort.reverse
        @onboarding_form_url = onboarding_form_url
        requested_section = params[:section].to_s
        @scroll_section_id = @sections.map(&:id).find { |id| id == requested_section }
      end

      format.csv do
        send_csv(LeadershipLedger.csv_rows(@sections), filename: "leadership-ledger-#{@year}.csv")
      end
    end
  end

  def roster
    @entries = LeadershipLedger.roster(@year)
  end

  def new
    @member = LeadershipMember.new(year: @year, role: LeadershipMember::ROLE_MEMBER)
    team_id = IdList.id(params[:team_id])
    if team_id && ledger_access.writes?(team_id) && Team.exists?(id: team_id)
      @member.team_id = team_id
    elsif params[:team_name].is_a?(String) && ledger_access.admin?
      @member.team_name = params[:team_name]
    end
    load_form_options(@member)
  end

  def create
    @member = LeadershipMember.new(member_params)
    unless submitted_team_allowed?(@member)
      return not_authorized_redirect("You do not have permission to add members to that team.",
                                     to: people_leadership_ledger_path(year: @year))
    end

    if @member.save
      redirect_to ledger_section_path(@member), success: "Member added."
    else
      load_form_options(@member)
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    load_form_options(@member)
  end

  def update
    @member.assign_attributes(member_params)
    unless submitted_team_allowed?(@member)
      return not_authorized_redirect("You do not have permission to move a member to that team.",
                                     to: people_leadership_ledger_path(year: @member.year_was || @year))
    end

    if @member.save
      redirect_to ledger_section_path(@member), success: saved_member_flash(@member)
    else
      load_form_options(@member)
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    year = @member.year
    section = LeadershipLedger.section_id(@member.team_id, @member.team_name)
    @member.destroy
    redirect_to people_leadership_ledger_path(year:, section:), success: "Member deleted."
  end

  def copy
    target_year = current_year
    # The button and its confirmation dialog name the years, so a page left open
    # across a season rollover must not copy a pair nobody confirmed.
    unless @is_current_year
      return redirect_to people_leadership_ledger_path(year: target_year),
                         error: "No members copied. The year changed to #{target_year} after that page loaded, " \
                                "so check this ledger before copying."
    end

    source_year = target_year - 1
    result = LeadershipLedger.copy_from_previous_year(target_year, ledger_access)

    if result.copied.positive?
      message = "#{helpers.pluralize(result.copied, "member")} copied from #{source_year}."
      message = "#{message} #{copy_failed_sentence(result.failed_names)}" if result.failed_names.any?
      redirect_to people_leadership_ledger_path(year: target_year), success: message
    elsif result.failed_names.any?
      redirect_to people_leadership_ledger_path(year: target_year),
                  error: "No members copied from #{source_year}. #{copy_failed_sentence(result.failed_names)}"
    else
      redirect_to people_leadership_ledger_path(year: target_year),
                  notice: "No members copied from #{source_year}. " \
                          "Everyone on the #{source_year} ledger is already on #{target_year}."
    end
  end

  def form_parts
    team_id = IdList.id(params[:team_id])
    person_id = IdList.id(params[:person_id])
    year = IdList.id(params[:year])

    @member = LeadershipMember.new(
      team_id: (team_id if team_id && ledger_access.writes?(team_id)),
      person_id:,
      year:
    )
    @team_members = @member.team_id ? LeadershipLedger.team_members(@member.team_id) : []
    @selected_person = load_other_person(@member.person_id, @team_members)
    @cycle_dates = LeadershipLedger.year_cycle(year)

    render layout: false
  end

  # Find by Callsign offers every account whatever its status because the
  # ledger reaches back to 1992.
  def suggest
    query = callsign_query
    people = Person.callsign_starting_with(query)
                   .order(:callsign)
                   .limit(LeadershipLedger::LOOKUP_LIMIT)
                   .select(:id, :callsign, :status)
    render_callsign_suggestions(people, query:, mode: "leadership")
  end

  private

  # The ledger tracks November 1 to October 31 seasons rather than calendar years,
  # so setup_year, @is_current_year, copy and the year selector all treat the
  # current season as this page's current year.
  def current_year
    LeadershipMember.current_season
  end

  # With no year asked for, the two read pages open on the newest year that has
  # members, so a season nobody has filled in yet does not open on an empty ledger.
  def setup_year
    super
    return if params[:year].present? || !action_name.in?(%w[index roster])

    @year = LeadershipMember.maximum(:year) || @year
    @is_current_year = (@year == current_year)
  end

  def request_authentication
    action_name == "suggest" ? head(:unauthorized) : super
  end

  def ledger_access
    @ledger_access ||= LeadershipLedger::Access.new(Current.person)
  end

  def require_write_access
    return if ledger_access.any?

    not_authorized_redirect("You do not have permission to edit any team on the Ranger Leadership Ledger.",
                            to: people_leadership_ledger_path(year: @year))
  end

  def require_admin_for_copy
    return if ledger_access.admin?

    not_authorized_redirect("Only an Admin may copy members from the previous year.",
                            to: people_leadership_ledger_path(year: @year))
  end

  def set_member
    @member = LeadershipMember.find(params.expect(:id))
    return if ledger_access.writes?(@member.team_id)

    not_authorized_redirect("You do not have permission to edit members of this team.",
                            to: people_leadership_ledger_path(year: @member.year))
  end

  def submitted_team_allowed?(member)
    return true if ledger_access.writes?(member.team_id)

    # Let a blank team fall through to the model's validation message rather
    # than refusing it as an authorization error.
    member.team_id.blank? && member.team_name.blank?
  end

  def member_params
    params.expect(leadership_member: [
      :team_id, :team_name, :person_id, :handle, :email, :year, :role,
      :join_date, :start_date, :end_date, :year_round_contributor, :notes
    ])
  end

  def load_form_options(member)
    @writable_teams = ledger_access.teams.order(:title).to_a
    @team_members = member.team_id && ledger_access.writes?(member.team_id) ? LeadershipLedger.team_members(member.team_id) : []
    @selected_person = load_other_person(member.person_id, @team_members)
    @cycle_dates = LeadershipLedger.year_cycle(member.year)
    @onboarding_form_url = onboarding_form_url
  end

  def onboarding_form_url
    Setting.get_value(Setting::CADRE_MEMBER_ON_OFF_BOARDING_FORM_URL).presence
  end

  def load_other_person(person_id, team_members)
    return nil if person_id.blank? || team_members.any? { |person| person.id == person_id }

    Person.select(:id, :callsign).find_by(id: person_id)
  end

  def ledger_section_path(member)
    people_leadership_ledger_path(
      year: member.year,
      section: LeadershipLedger.section_id(member.team_id, member.team_name)
    )
  end

  def copy_failed_sentence(failed_names)
    shown = failed_names.first(10)
    extra = failed_names.size - shown.size
    list = if extra.positive?
             "#{shown.join(", ")}, and #{extra} more"
           else
             shown.to_sentence
           end
    "#{failed_names.size} could not be copied: #{list}. Add them by hand."
  end

  def saved_member_flash(member)
    sentences = ["Member saved."]

    closed = member.years_closed
    if closed.any?
      noun = closed.one? ? "record" : "records"
      sentences << "The end date was also set on their #{closed.uniq.to_sentence} #{noun}."
    end

    left_open = member.years_left_open
    if left_open.any?
      sentences << if left_open.one?
                     "Their #{left_open.first} record starts after that date, so it was left open."
                   else
                     "Their #{left_open.uniq.to_sentence} records start after that date, so they were left open."
                   end
    end

    sentences.join(" ")
  end

  def clean_filter_params
    raw = scoped_params(:filter, :team, :role, :name)
    known = UiComponents::FilterBarHelper.method(:known_filter)

    names_by_key = LeadershipLedger.names(@all_sections).index_by(&:downcase)
    matched_name = raw[:name].is_a?(String) ? names_by_key[raw[:name].strip.downcase] : nil

    UiComponents::FilterBarHelper.active_filters(
      team: known.call(raw[:team], @all_sections.map(&:id)),
      role: known.call(raw[:role], VALID_ROLES),
      name: known.call(matched_name, names_by_key.values)
    )
  end
end
