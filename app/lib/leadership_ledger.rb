# frozen_string_literal: true

# Queries, grouping, filtering, CSV export, roster building, year copying and
# per-team write access for the Ranger Leadership Ledger.
module LeadershipLedger
  FORMER = "former"
  LOOKUP_LIMIT = 8

  CSV_HEADINGS = [
    "Branch",
    "Team",
    "Callsign or Handle",
    "Ranger?",
    "Role",
    "Join Date",
    "Event Cycle Start",
    "End Date",
    "Left Mid-Cycle",
    "Event Cycle Days",
    "Tenure",
    "Tenure Days",
    "Tenure Estimated",
    "40hrs Year-Round",
    "Cadre Directory?",
    "Notes"
  ].freeze

  # What one person may add, change and delete on the ledger. Worked out once
  # per request: zero queries for an Admin, one query for everyone else.
  class Access
    def initialize(person)
      @person = person
      @admin = person&.has_role?(Role::ADMIN) || false
      @writable_team_ids = load_writable_team_ids
    end

    def admin? = @admin

    def writes?(team_id)
      return false unless @person
      return true if admin?

      id = normalize_team_id(team_id)
      id.present? && @writable_team_ids.include?(id)
    end

    def any?
      return false unless @person

      admin? || @writable_team_ids.any?
    end

    def teams
      return Team.none unless @person
      return Team.all if admin?

      @writable_team_ids.empty? ? Team.none : Team.where(id: @writable_team_ids)
    end

    private

    # Cadre/delegation memberships (inactive teams included) and managed teams,
    # fetched in a single query.
    def load_writable_team_ids
      return Set.new if !@person || admin?

      cadre_or_delegation = Team.where(
        type: [Team::TYPE_CADRE, Team::TYPE_DELEGATION],
        id: PersonTeam.where(person_id: @person.id).select(:team_id)
      )
      managed = Team.where(id: TeamManager.where(person_id: @person.id).select(:team_id))
      cadre_or_delegation.or(managed).pluck(:id).to_set
    end

    def normalize_team_id(team_id)
      return team_id if team_id.is_a?(Integer)
      return team_id.to_i if team_id.is_a?(String) && team_id.match?(/\A\d+\z/)

      nil
    end
  end

  Section = Data.define(:team, :team_name, :everyone, :members) do
    def title = team&.title || team_name

    def id = LeadershipLedger.section_id(team&.id, team_name)

    # Counts and representatives describe the whole team for the year, so they
    # deliberately ignore any active filter and read from `everyone`.
    def current_count = everyone.count { |row| !row.former? }

    def former_count = everyone.count(&:former?)

    def ops_reps = everyone.select { |row| !row.former? && row.role == LeadershipMember::ROLE_OPS_REP }
  end

  RosterEntry = Data.define(:member, :teams)
  CopyResult = Data.define(:copied, :failed_names)

  class << self
    # parameterize alone gives two different names the same slug (such as
    # "Ops Team" and "Ops-Team"), and an empty one for a name with no Latin
    # letters, so a short digest of the grouping key rides along and one id is
    # always one section.
    def section_id(team_id, team_name)
      return "ledger-team-#{team_id}" if team_id.present?

      key = name_key(team_name)
      "ledger-name-#{key.parameterize.presence || "team"}-#{Digest::SHA256.hexdigest(key)[0, 8]}"
    end

    def sections(year)
      rows = LeadershipMember.where(year:).includes(:person, :team).to_a

      rows.group_by { |row| row.team_id ? [:team, row.team_id] : [:name, name_key(row.team_name)] }
          .values
          .map do |group|
            sorted = sort_members(group)
            first = group.min_by(&:id)
            Section.new(
              team: first.team,
              team_name: first.team_id ? nil : first.team_name,
              everyone: sorted,
              members: sorted
            )
          end
          .sort_by do |section|
            [section.team&.id == Team::COUNCIL_CADRE ? 0 : 1, section.title.downcase, section.team ? 0 : 1,
             section.team&.id || 0]
          end
    end

    # Distinct member names across the year's sections, sorted and deduplicated
    # without regard to letter case (keeping the first spelling in sorted order).
    def names(sections)
      sections.flat_map(&:everyone)
              .filter_map { |row| row.name.presence }
              .sort_by { |name| [name.downcase, name] }
              .uniq(&:downcase)
    end

    # Narrows sections by team id, role (or FORMER), and exact case-insensitive name.
    def filter(sections, filter)
      criteria = (filter || {}).to_h.with_indifferent_access
      team_filter = criteria[:team].presence
      role_filter = criteria[:role].presence
      name_filter = criteria[:name].to_s.strip.downcase.presence

      sections.filter_map do |section|
        next if team_filter && section.id != team_filter

        matched = section.members.select do |row|
          matches_role?(row, role_filter) &&
            (name_filter.nil? || row.name.to_s.downcase == name_filter)
        end
        next if matched.empty?

        section.with(members: matched)
      end
    end

    def csv_rows(sections)
      rows = [CSV_HEADINGS]

      sections.each do |section|
        branch = section.team&.branch
        branch_label = branch && branch != Team::BRANCH_NONE ? branch : ""
        team_label = section.team && !section.team.active ? "#{section.title} (inactive)" : section.title

        section.members.each do |row|
          tenure = row.tenure_days
          rows << [
            branch_label,
            team_label,
            row.name,
            yes_no(row.ranger?),
            row.role_label,
            row.join_date&.iso8601.to_s,
            row.start_date.iso8601,
            row.end_date&.iso8601.to_s,
            yes_no(row.left_mid_season?),
            row.days,
            row.tenure_text.to_s,
            tenure.nil? ? "" : tenure,
            tenure.nil? ? "" : yes_no(row.tenure_estimated?),
            yes_no(row.year_round_contributor),
            yes_no(row.cadre_directory?),
            row.notes.to_s
          ]
        end
      end

      rows
    end

    def roster(year)
      rows = LeadershipMember.where(year:, end_date: nil).includes(:person, :team).to_a

      rows.group_by { |row| row.person_id ? [:person, row.person_id] : [:handle, row.handle.downcase] }
          .values
          .map do |group|
            member = group.min_by(&:id)
            teams = group.map(&:team_title).uniq(&:downcase).sort_by(&:downcase)
            RosterEntry.new(member:, teams:)
          end
          .sort_by { |entry| entry.member.name.to_s.downcase }
    end

    # Skips a seat whenever ANY row already exists for it in `year` (open or
    # ended), so someone who already left during the year is not re-added.
    def copy_from_previous_year(year, access)
      return CopyResult.new(copied: 0, failed_names: []) unless access.any?

      previous_year = year - 1
      source = LeadershipMember.where(year: previous_year, end_date: nil).order(:id).to_a
      existing = LeadershipMember.where(year:)
                                 .pluck(:person_id, :handle, :team_id, :team_name)
                                 .to_set { |pid, h, tid, tn| seat_key(pid, h, tid, tn) }

      copied = 0
      failed_names = []
      ApplicationRecord.transaction do
        source.each do |row|
          next unless access.writes?(row.team_id)

          key = seat_key(row.person_id, row.handle, row.team_id, row.team_name)
          next if existing.include?(key)

          copy = LeadershipMember.new(
            person_id: row.person_id,
            handle: row.handle,
            email: row.email,
            year:,
            team_id: row.team_id,
            team_name: row.team_name,
            role: row.role,
            join_date: row.join_date,
            start_date: LeadershipMember.cycle_start(year),
            end_date: nil,
            year_round_contributor: false,
            notes: row.notes
          )
          copy.audit_reason = "Copied from the #{previous_year} ledger."
          if copy.save
            existing.add(key)
            copied += 1
          else
            failed_names << row.name
          end
        end
      end

      CopyResult.new(copied:, failed_names:)
    end

    def years
      (LeadershipMember.distinct.pluck(:year) | [LeadershipMember.current_season]).sort.reverse
    end

    def team_members(team_id)
      return [] if team_id.blank?

      Person.joins(:person_team)
            .where(person_team: { team_id: })
            .order(:callsign)
            .select(:id, :callsign)
            .to_a
    end

    # The window the 40-hours question asks about (November 1 of the prior year
    # through the Sunday eight days before Labor Day), not the membership cycle.
    def year_cycle(year)
      return nil unless year.is_a?(Integer) && year.between?(LeadershipMember::FIRST_YEAR, LeadershipMember.current_season)

      cycle_start = LeadershipMember.cycle_start(year)
      cycle_end = (EventDate.first_monday_of_september(year) - 8.days).to_date
      [cycle_start, cycle_end]
    end

    private

    def name_key(name) = name.to_s.downcase

    def sort_members(rows)
      rows.sort_by { |row| [row.name.to_s.downcase, row.start_date, row.id || 0] }
    end

    # A row with an end date displays as "Former Member" regardless of its
    # stored role, so filtering by a role matches only current members.
    def matches_role?(row, role)
      return true if role.blank?
      return row.former? if role == FORMER
      return !row.former? && row.role == role if LeadershipMember::ROLES.include?(role)

      true
    end

    def yes_no(value) = value ? "yes" : "no"

    def seat_key(person_id, handle, team_id, team_name)
      [person_id, handle&.downcase, team_id, team_name&.downcase]
    end
  end
end
