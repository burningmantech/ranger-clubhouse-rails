# frozen_string_literal: true

module People::LeadershipLedgerHelper
  FILTER_LABELS = {
    team: "Team",
    role: "Role",
    name: "Callsign or Handle"
  }.freeze

  ROLE_FILTER_LABELS = LeadershipMember::ROLE_LABELS.merge(
    LeadershipLedger::FORMER => LeadershipMember::FORMER_MEMBER
  ).freeze

  OTHER_RANGERS_GROUP = "Other Rangers"

  # The facts-line label for whether a row belongs to a Clubhouse team; the
  # page's How This Page Works slide-out quotes it too.
  CADRE_DIRECTORY = "Cadre Directory"

  # The button label on the onboarding form card.
  BOARDING_FORM_LABEL = "Open the Boarding Form"

  TEAM_TYPE_ORDER = [Team::TYPE_CADRE, Team::TYPE_DELEGATION, Team::TYPE_TEAM].freeze

  DELETE_CONFIRM_MESSAGE = "DO NOT DELETE THE RECORD, edit the data in the \"End Date\" column to reflect the date " \
                           "they left the cadre. Only delete the record in case of an accidental add."

  # A member's callsign (a link for readers who can open person pages), or their
  # handle marked as someone without a Clubhouse account.
  def leadership_member_name(member)
    if !member.person
      safe_join([member.handle, " ", ui_badge("not ranger", :secondary, class: "whitespace-nowrap")])
    elsif can_view_person_page?
      callsign_link(member.person)
    else
      member.name
    end
  end

  # The Email column, drawn only for readers who may see email addresses: the
  # person's, or the one kept on a handle row, with a copy control.
  def leadership_member_email(member)
    email = member.person&.email || member.email
    return value_or_dash(nil) if email.blank?

    clipboard_button(email, label: "Copy #{member.name}'s email address") do
      mail_to(email, class: LinkHelper::TABLE_LINK_CLASSES)
    end
  end

  # "current member" for an open row; otherwise the stored end date, with a
  # muted second line when the person left before the season's last day.
  def leadership_end_date_cell(member)
    return tag.span("current member", class: "text-stone-muted") unless member.former?

    date_text = ymd_format(member.end_date)
    return date_text unless member.left_mid_season?

    safe_join([date_text, " ", tag.div("left mid-cycle", class: "text-stone-muted")])
  end

  def leadership_tenure_estimate_label(member)
    "Estimated: the Join Date is not recorded, so Tenure counts from #{mdy_format(member.tenure_counted_from)}"
  end

  def leadership_tenure_text(member) = member.tenure_text

  def leadership_tenure_full_label(member)
    parts = member.tenure_parts
    return nil unless parts

    years, months, days = parts
    segments = []
    segments << pluralize(years, "year") if years.positive?
    segments << pluralize(months, "month") if years.positive? || months.positive?
    segments << pluralize(days, "day")
    segments.join(", ")
  end

  def leadership_tenure_cell(member)
    text = leadership_tenure_text(member)
    return value_or_dash(nil) if text.nil?

    full_label = leadership_tenure_full_label(member)
    visual = tag.span(
      text,
      class: (member.tenure_estimated? ? "text-stone-muted" : nil),
      title: full_label,
      aria: { hidden: true }
    )
    parts = [visual, tag.span(full_label, class: "sr-only")]
    if member.tenure_estimated?
      parts << fa_icon("circle-question", :solid, label: leadership_tenure_estimate_label(member), start: 1)
    end
    safe_join(parts)
  end

  def leadership_yes_no(value) = value ? "yes" : "no"

  def leadership_section_title(section)
    return section.title if section.team.nil? || section.team.active

    safe_join([section.title, " ", ui_badge("Inactive", :warning, size: "base", class: "whitespace-nowrap")])
  end

  def leadership_section_facts(section)
    parts = if section.team
              team = section.team
              team_parts = []
              team_parts << "#{team.branch} branch" if team.branch.present? && team.branch != Team::BRANCH_NONE
              team_parts << TeamManagement::TYPE_LABELS.fetch(team.type, team.type)
              team_parts << mail_to(team.email) if team.email.present?
              team_parts << "#{CADRE_DIRECTORY}: yes"
              team_parts
            else
              ["No Clubhouse team", "#{CADRE_DIRECTORY}: no"]
            end

    counts = pluralize(section.current_count, "current member")
    counts = "#{counts}, #{section.former_count} former" if section.former_count.positive?
    parts << counts

    safe_join(parts, " · ")
  end

  def leadership_ops_rep_names(section)
    section.ops_reps.map(&:name).to_sentence
  end

  def leadership_team_filter_options(sections)
    filter_select_options(sections.to_h { |section| [section.id, section.title] })
  end

  def leadership_role_filter_options
    filter_select_options(ROLE_FILTER_LABELS)
  end

  def leadership_name_filter_options(sections)
    filter_select_options(LeadershipLedger.names(sections).index_with(&:itself))
  end

  def leadership_filter_chips(filter_params, sections, year)
    team_titles = sections.to_h { |section| [section.id, section.title] }
    value_label = lambda do |key, value|
      case key
      when :team then team_titles.fetch(value, value)
      when :role then ROLE_FILTER_LABELS.fetch(value, value)
      else value
      end
    end

    filter_chips(filter_params, FILTER_LABELS, value_label:) do |remaining|
      people_leadership_ledger_path(leadership_ledger_query_params(year, remaining))
    end
  end

  def leadership_ledger_query_params(year, filter_params)
    query = { year: }
    query[:filter] = filter_params if filter_params.any?
    query
  end

  def leadership_year_selector_keep(filter_params)
    filter_params.transform_keys { |key| "filter[#{key}]" }
  end

  def leadership_add_member_path(year, section = nil)
    if section.nil?
      people_new_leadership_ledger_member_path(year:)
    elsif section.team
      people_new_leadership_ledger_member_path(year:, team_id: section.team.id)
    else
      people_new_leadership_ledger_member_path(year:, team_name: section.team_name)
    end
  end

  # The Copy button's label; the confirm dialog and the How This Page Works slide-out quote it too.
  def leadership_copy_label(year) = "Copy #{year - 1} Members"

  def leadership_copy_confirm(year)
    label = leadership_copy_label(year)
    confirm_modal_dialog(
      title: label,
      message: "Copy the #{year - 1} members to #{year}? Everyone with no end date on the #{year - 1} ledger " \
               "is added to #{year}. Anyone already on the #{year} ledger is skipped.",
      confirm_label: label
    )
  end

  def leadership_team_form_options(teams, selected)
    by_type = teams.group_by(&:type)
    groups = (TEAM_TYPE_ORDER + (by_type.keys - TEAM_TYPE_ORDER).sort).filter_map do |type|
      group_teams = by_type[type]
      next if group_teams.blank?

      label = TeamManagement::TYPE_LABELS.fetch(type, type)
      options = group_teams.sort_by { |team| team.title.downcase }.map { |team| [title_marking_inactive(team), team.id] }
      [label, options]
    end
    grouped_options_for_select(groups, selected)
  end

  def leadership_person_form_options(team_members, selected_person, selected_id)
    groups = []
    if team_members.any?
      groups << ["Current Team Members", team_members.map { |person| [person.callsign, person.id] }]
    end
    if selected_person
      groups << [OTHER_RANGERS_GROUP, [[selected_person.callsign, selected_person.id]]]
    end
    grouped_options_for_select(groups, selected_id)
  end

  def leadership_role_form_options
    LeadershipMember::ROLE_LABELS.map { |value, label| [label, value] }
  end

  def leadership_return_year(member, fallback_year)
    if member.year.is_a?(Integer) && member.year.between?(LeadershipMember::FIRST_YEAR, LeadershipMember.current_season)
      member.year
    else
      fallback_year
    end
  end

  def leadership_cycle_dates_label(cycle_dates)
    return nil unless cycle_dates

    start_date, end_date = cycle_dates
    "(#{month_day_format(start_date)}, #{start_date.year} to #{month_day_format(end_date)}, #{end_date.year})"
  end

  def leadership_season_range(year)
    "#{mdy_format(LeadershipMember.cycle_start(year))} to #{mdy_format(LeadershipMember.cycle_end(year))}"
  end
end
