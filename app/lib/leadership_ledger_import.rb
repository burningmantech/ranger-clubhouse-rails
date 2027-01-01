# frozen_string_literal: true

require "zlib"

# Imports historical Ranger Leadership Ledger rows from an .xlsx workbook into
# leadership_member. Reads the zip archive using stdlib Zlib and Nokogiri so
# production does not depend on a zip gem.
class LeadershipLedgerImport
  class Error < StandardError; end

  AUDIT_REASON = "Imported from the leadership spreadsheet."
  JOIN_DATE_AUDIT_REASON = "Join date set from the leadership spreadsheet."
  EXCEL_EPOCH = Date.new(1899, 12, 30)
  HEADER_SEARCH_LIMIT = 5

  # Historical shorthand and renamed teams mapped to their current Clubhouse
  # team titles. Names not listed here fall back to an exact title match and
  # then to a typed team_name.
  TEAM_TITLES = {
    "burn safety" => "Burn Safety Cadre",
    "command" => "Command Cadre",
    "communications" => "Comms Cadre",
    "community events" => "Community Events Cadre",
    "deep desert patrol" => "Deep Desert Patrol Cadre",
    "echelon field" => "Field Support Cadre",
    "field echelon" => "Field Support Cadre",
    "field support" => "Field Support Cadre",
    "gerlach patrol" => "Gerlach Patrol Cadre",
    "green dot" => "Green Dot Cadre",
    "hq" => "HQ Window Cadre",
    "hq echelon" => "HQ Window Cadre",
    "hq window" => "HQ Window Cadre",
    "intercept" => "Intercept Cadre",
    "leal" => "LEAL Cadre",
    "lnt compliance" => "LNT Compliance Cadre",
    "logistics coordinator" => "Logistics Coordination",
    "mentor" => "Mentor Cadre",
    "ood" => "OODs",
    "operator" => "Operator Delegation",
    "personnel investigator" => "Personnel Investigators",
    "quartermaster" => "Quartermaster Team",
    "regional" => "Regionals Cadre",
    "regionals" => "Regionals Cadre",
    "ride" => "RIDE Delegation",
    "rnr" => "RNR Cadre",
    "sandman" => "Sandman Cadre",
    "site" => "SITE Cadre",
    "tech" => "Tech Cadre",
    "tow" => "Tow Cadre",
    "training" => "Training Academy",
    "troubleshooter" => "Troubleshooter Delegation",
    "vc" => "Volunteer Coords. Team",
    "vc cadre" => "Volunteer Coords. Cadre",
    "vest" => "VEST Delegation",
    "wesl" => "WESL Delegation"
  }.freeze

  Sheet = Data.define(:name, :rows)
  EndDateReport = Data.define(:gaps, :former_without_end_date, :left_open_before_start)
  JoinDateReport = Struct.new(
    :from_sheet, :from_team_log, :first_tab_default_only, :guard_count, :guard_rows,
    :fill_invalid_count, :fill_invalid_rows,
    keyword_init: true
  )
  TabSummary = Struct.new(:year, :read, :imported, :already, :join_dates_filled, :skipped, :without_handle, :skip_reasons)
  RowEntry = Struct.new(
    :year, :row_number, :handle_raw, :person, :handle, :email,
    :team, :team_name, :role, :former_role, :join_date, :start_date, :start_date_defaulted, :end_date, :end_date_source,
    :year_round_contributor, :notes, :parse_errors,
    keyword_init: true
  ) do
    def seat_key
      [
        person ? [:person, person.id] : [:handle, handle.to_s.downcase],
        team ? [:team, team.id] : [:name, team_name.to_s.downcase]
      ]
    end
  end

  class << self
    # Reads an .xlsx file into an Array of Sheet structs (name, rows), where
    # each row is [row_number, { col_index => stripped_string }]. Formula cells
    # read as blank so =TODAY() placeholders do not look like end dates.
    def read_workbook(path)
      raise Error, "Workbook file not found: #{path}" if path.blank? || !File.file?(path)
      raise Error, "Workbook file is not readable: #{path}" unless File.readable?(path)

      data = File.binread(path)
      entries = parse_zip_entries(data)

      workbook_xml = extract_entry(data, entries, "xl/workbook.xml")
      rels_xml = extract_entry(data, entries, "xl/_rels/workbook.xml.rels")
      shared_strings = parse_shared_strings(extract_optional_entry(data, entries, "xl/sharedStrings.xml"))

      rels = parse_relationships(rels_xml)
      parse_workbook_sheets(workbook_xml).map do |name, rel_id|
        target = rels[rel_id]
        raise Error, "Missing worksheet relationship #{rel_id} for tab #{name}." unless target

        sheet_xml = extract_entry(data, entries, target)
        Sheet.new(name:, rows: parse_sheet_rows(sheet_xml, shared_strings))
      end
    end

    # Computes inferred and cascaded end dates in memory over every mapped row
    # across all year tabs before validation or persistence.
    def resolve_end_dates(entries, workbook_years)
      sorted_years = workbook_years.sort.uniq
      next_year_for = {}
      gaps = []
      sorted_years.each_cons(2) do |yr, next_yr|
        next_year_for[yr] = next_yr
        next unless next_yr > yr + 1

        missing = ((yr + 1)...next_yr).to_a
        missing_label = missing.one? ? missing.first.to_s : "#{missing.first}-#{missing.last}"
        gaps << "No tab for #{missing_label}: #{yr} was compared with #{next_yr}."
      end

      keys_by_year = Hash.new { |hash, yr| hash[yr] = Set.new }
      entries.each { |entry| keys_by_year[entry.year] << entry.seat_key }

      today = Current.today.to_date
      former_without_end_date = []
      left_open = []
      left_open_seen = Set.new

      record_left_open = lambda do |entry, reason|
        marker = [entry.year, entry.row_number]
        return unless left_open_seen.add?(marker)

        left_open << "#{entry.year} row #{entry.row_number}: left open, #{reason}."
      end

      # Former Member rows without a typed end date close October 31 of their
      # tab year regardless of the next tab, unless October 31 is in the future
      # or precedes start_date.
      entries.each do |entry|
        next if entry.parse_errors.any? || entry.end_date.present? || !entry.former_role

        former_without_end_date << "#{entry.year} row #{entry.row_number}"
        oct_31 = LeadershipMember.cycle_end(entry.year)
        if oct_31 > today
          record_left_open.call(entry, "the event cycle has not ended")
        elsif entry.start_date && entry.start_date > oct_31
          record_left_open.call(entry, "the inferred end date is before the start date")
        else
          entry.end_date = oct_31
          entry.end_date_source = :inferred
        end
      end

      # Rule 2: no typed end date and absent from the next year tab present ->
      # left October 31 of the row's own year, unless that is in the future or
      # precedes start_date.
      entries.each do |entry|
        next if entry.parse_errors.any? || entry.end_date.present?
        next if left_open_seen.include?([entry.year, entry.row_number])

        next_yr = next_year_for[entry.year]
        next unless next_yr
        next if keys_by_year[next_yr].include?(entry.seat_key)

        oct_31 = LeadershipMember.cycle_end(entry.year)
        if oct_31 > today
          record_left_open.call(entry, "the event cycle has not ended")
        elsif entry.start_date && entry.start_date > oct_31
          record_left_open.call(entry, "the inferred end date is before the start date")
        else
          entry.end_date = oct_31
          entry.end_date_source = :inferred
        end
      end

      # Rule 3: mirror LeadershipMember#close_earlier_open_records in year order.
      valid_entries = entries.select { |entry| entry.parse_errors.empty? }
      valid_entries.group_by(&:seat_key).each_value do |seat_rows|
        ordered = seat_rows.sort_by { |row| [row.year, row.row_number] }
        ordered.each do |row|
          next unless row.end_date

          ordered.each do |earlier|
            break if earlier.year >= row.year
            next if earlier.end_date.present?

            if row.end_date > today
              record_left_open.call(earlier, "the copied end date is in the future")
              next
            elsif earlier.start_date > row.end_date
              record_left_open.call(earlier, "the inferred end date is before the start date")
              next
            end

            earlier.end_date = row.end_date
            earlier.end_date_source = :copied
          end
        end
      end

      EndDateReport.new(gaps:, former_without_end_date:, left_open_before_start: left_open)
    end

    def parse_date(raw)
      return nil if raw.blank?
      return EXCEL_EPOCH + raw.to_i if raw.match?(/\A\d+(?:\.\d+)?\z/)

      Date.iso8601(raw)
    rescue Date::Error
      :unreadable
    end

    private

    def parse_zip_entries(data)
      eocd = find_eocd(data)
      entry_count, cd_size, cd_offset = data.byteslice(eocd + 10, 10).unpack("vVV")
      raise Error, "Not a valid .xlsx zip archive." if cd_offset + cd_size > eocd

      entries = {}
      offset = cd_offset
      entry_count.times do
        raise Error, "Not a valid .xlsx zip archive." if offset + 46 > eocd
        raise Error, "Not a valid .xlsx zip archive." unless data.byteslice(offset, 4) == "PK\x01\x02".b

        method = data.byteslice(offset + 10, 2).unpack1("v")
        compressed_size = data.byteslice(offset + 20, 4).unpack1("V")
        name_len, extra_len, comment_len = data.byteslice(offset + 28, 6).unpack("vvv")
        local_offset = data.byteslice(offset + 42, 4).unpack1("V")
        name = data.byteslice(offset + 46, name_len).force_encoding(Encoding::UTF_8)

        entries[name] = { method:, compressed_size:, local_offset: }
        offset += 46 + name_len + extra_len + comment_len
      end
      entries
    end

    def find_eocd(data)
      raise Error, "Not a valid .xlsx zip archive." if data.bytesize < 22

      min_pos = [0, data.bytesize - 22 - 65_535].max
      pos = data.bytesize - 22
      while pos >= min_pos
        pos = data.rindex("PK\x05\x06".b, pos)
        break unless pos

        comment_len = data.byteslice(pos + 20, 2).unpack1("v")
        return pos if pos + 22 + comment_len == data.bytesize

        pos -= 1
      end
      raise Error, "Not a valid .xlsx zip archive."
    end

    def extract_entry(data, entries, name)
      content = extract_optional_entry(data, entries, name)
      raise Error, "Workbook is missing required part #{name}." unless content

      content
    end

    def extract_optional_entry(data, entries, name)
      entry = entries[name]
      return nil unless entry

      local_offset = entry[:local_offset]
      raise Error, "Corrupt zip entry for #{name}." unless data.byteslice(local_offset, 4) == "PK\x03\x04".b

      local_name_len, local_extra_len = data.byteslice(local_offset + 26, 4).unpack("vv")
      payload_offset = local_offset + 30 + local_name_len + local_extra_len
      compressed = data.byteslice(payload_offset, entry[:compressed_size])

      case entry[:method]
      when 0
        compressed
      when 8
        inflater = Zlib::Inflate.new(-Zlib::MAX_WBITS)
        begin
          inflater.inflate(compressed)
        ensure
          inflater.close
        end
      else
        raise Error, "Unsupported zip compression method #{entry[:method]} for #{name}."
      end
    rescue Zlib::Error => e
      raise Error, "Could not decompress #{name}: #{e.message}"
    end

    def parse_xml(xml)
      doc = Nokogiri::XML(xml)
      doc.remove_namespaces!
      doc
    end

    def parse_workbook_sheets(xml)
      parse_xml(xml).xpath("//sheets/sheet").map { |sheet| [sheet["name"].to_s, sheet["id"].to_s] }
    end

    def parse_relationships(xml)
      parse_xml(xml).xpath("//Relationship").each_with_object({}) do |rel, map|
        target = rel["Target"].to_s.sub(%r{\A/+}, "")
        target = "xl/#{target}" unless target.start_with?("xl/")
        map[rel["Id"].to_s] = target
      end
    end

    def parse_shared_strings(xml)
      return [] unless xml

      parse_xml(xml).xpath("//si").map { |si| si.xpath(".//t").map(&:text).join }
    end

    def parse_sheet_rows(xml, shared_strings)
      rows = []
      fallback_row = 0

      parse_xml(xml).xpath("//sheetData/row").each do |row_node|
        fallback_row += 1
        row_num = row_node["r"]&.to_i || fallback_row
        cells = {}
        fallback_col = 0

        row_node.xpath("./c").each do |cell|
          col = column_index(cell["r"]) || fallback_col
          fallback_col = col + 1

          # Any formula cell (including shared formulas with an empty <f/>) reads
          # as blank so =TODAY() in End Date is never treated as a leave date.
          next if cell.at_xpath("./f")

          raw = cell_text(cell, shared_strings)
          value = raw&.strip
          cells[col] = value if value.present?
        end

        rows << [row_num, cells] if cells.any?
      end

      rows
    end

    def cell_text(cell, shared_strings)
      case cell["t"]
      when "s"
        idx = Integer(cell.at_xpath("./v")&.text, exception: false)
        idx ? shared_strings[idx] : nil
      when "inlineStr"
        cell.xpath("./is//t").map(&:text).join
      when "e"
        nil
      else
        cell.at_xpath("./v")&.text
      end
    end

    def column_index(ref)
      letters = ref.to_s[/\A[A-Za-z]+/]
      return nil unless letters

      letters.upcase.each_byte.reduce(0) { |acc, byte| (acc * 26) + (byte - 64) } - 1
    end
  end

  def initialize(path, commit: false)
    @path = path
    @commit = commit
    @people_by_handle = {}
    @teams_by_title = {}
    @teams_by_id = {}
    @team_counts = Hash.new { |hash, key| hash[key] = { team: nil, count: 0 } }
    @handle_records = Hash.new { |hash, key| hash[key] = { handle: nil, years: Set.new, has_email: false } }
    @not_confirmed_rows = []
  end

  def run
    sheets = self.class.read_workbook(@path)
    load_teams

    year_tabs = []
    skipped_tabs = []
    sheets.each do |sheet|
      if sheet.name.match?(/\A\d{4}\z/)
        year_tabs << sheet
      else
        skipped_tabs << sheet.name
      end
    end

    tab_summaries = {}
    entries = []
    year_tabs.each do |sheet|
      year = sheet.name.to_i
      summary = TabSummary.new(year, 0, 0, 0, 0, 0, 0, Hash.new { |hash, msg| hash[msg] = [] })
      tab_summaries[year] = summary

      header_row_num, cols = locate_columns(sheet.rows)
      unless cols
        skipped_tabs << "#{sheet.name} (missing Handle or Team column)"
        tab_summaries.delete(year)
        next
      end

      sheet.rows.each do |row_num, cells|
        next if row_num <= header_row_num

        handle_raw = cells[cols[:handle]]
        if handle_raw.blank?
          summary.without_handle += 1
          next
        end

        summary.read += 1
        if cols[:confirmed] && no?(cells[cols[:confirmed]])
          summary.skipped += 1
          @not_confirmed_rows << "#{year} row #{row_num}: marked not confirmed."
          next
        end

        entries << map_row(year, row_num, cells, cols)
      end
    end

    end_date_report = self.class.resolve_end_dates(entries, tab_summaries.keys)
    join_date_report = resolve_join_dates(entries)

    to_save = []
    to_fill = []
    planned_keys = Set.new
    planned_fill_ids = Set.new
    entries.each do |entry|
      summary = tab_summaries[entry.year]
      if entry.parse_errors.any?
        record_skip(summary, entry.row_number, entry.parse_errors.join(" "))
        next
      end

      member = build_member(entry)
      existing_rows = existing_ledger_rows(member)
      if existing_rows.any?
        summary.already += 1
        queue_join_date_fills(existing_rows, entry, summary, to_fill, planned_fill_ids, join_date_report)
        next
      end

      key = member_dedup_key(member)
      if planned_keys.include?(key)
        record_skip(summary, entry.row_number, duplicate_message(member))
        next
      end

      if member.valid?
        planned_keys << key
        to_save << member
        summary.imported += 1
      else
        record_skip(summary, entry.row_number, member.errors.full_messages.join(" "))
      end
    end

    if @commit && (to_save.any? || to_fill.any?)
      ApplicationRecord.transaction do
        to_save.each(&:save!)
        to_fill.each(&:save!)
      end
    end

    format_report(tab_summaries.values, entries, skipped_tabs, end_date_report, join_date_report)
  end

  private

  def load_teams
    Team.order(:id).each do |team|
      @teams_by_id[team.id] = team
      key = team.title.downcase
      @teams_by_title[key] ||= team
    end
  end

  def resolve_person(handle)
    return @people_by_handle[handle] if @people_by_handle.key?(handle)

    @people_by_handle[handle] = Person.resolve_callsign(handle)
  end

  def locate_columns(rows)
    header_row = rows.find do |row_num, cells|
      row_num <= HEADER_SEARCH_LIMIT && cells.values.any? { |value| normalize_heading(value) == "handle" }
    end
    return nil unless header_row

    header_row_num, cells = header_row
    cols = {}
    cells.each do |index, raw|
      heading = normalize_heading(raw)
      case heading
      when "team or role", "team"
        cols[:team] ||= index
      when "branch"
        cols[:branch] ||= index
      when "handle"
        cols[:handle] ||= index
      when "role"
        cols[:role] ||= index
      when "start date"
        cols[:start] ||= index
      when "end date"
        cols[:end] ||= index
      when "ops main?"
        cols[:ops_main] ||= index
      when "ops backup?"
        cols[:ops_backup] ||= index
      when "consulting / emeritus", "consulting/emeritus"
        cols[:emeritus] ||= index
      when "year- round?", "year-round?"
        cols[:year_round] ||= index
      else
        if heading.include?("email")
          cols[:email] ||= index
        elsif heading.start_with?("40hrs")
          cols[:year_round] ||= index
        elsif heading.start_with?("notes")
          cols[:notes] ||= index
        elsif heading.match?(/\A(?:confirmed \d{4}|\d{4}\?)\z/)
          cols[:confirmed] ||= index
        end
      end
    end

    return nil unless cols[:handle] && cols[:team]

    [header_row_num, cols]
  end

  def normalize_heading(text)
    text.to_s.gsub(/\s+/, " ").strip.downcase
  end

  def map_row(year, row_num, cells, cols)
    handle_raw = cells[cols[:handle]]
    person = resolve_person(handle_raw)
    email_raw = cols[:email] ? cells[cols[:email]] : nil

    if person
      handle = nil
      email = nil
    else
      handle = handle_raw
      email = email_raw
      record_unmatched_handle(handle_raw, year, email_raw.present?)
    end

    branch_raw = cols[:branch] ? cells[cols[:branch]] : nil
    team_raw = cells[cols[:team]]
    team, team_name = resolve_team(branch_raw, team_raw)

    parse_errors = []
    start_raw = cols[:start] ? cells[cols[:start]] : nil
    start_date_defaulted = start_raw.blank?
    start_date = if start_raw.present?
                   parsed = self.class.parse_date(start_raw)
                   if parsed == :unreadable
                     parse_errors << "The start date is not a date we could read."
                     nil
                   else
                     parsed
                   end
                 else
                   LeadershipMember.cycle_start(year)
                 end

    end_raw = cols[:end] ? cells[cols[:end]] : nil
    end_date = nil
    end_date_source = nil
    if end_raw.present?
      parsed = self.class.parse_date(end_raw)
      if parsed == :unreadable
        parse_errors << "The end date is not a date we could read."
      else
        end_date = parsed
        end_date_source = :typed
      end
    end

    RowEntry.new(
      year:,
      row_number: row_num,
      handle_raw:,
      person:,
      handle:,
      email:,
      team:,
      team_name:,
      role: resolve_role(cells, cols),
      former_role: former_role?(cells, cols),
      start_date:,
      start_date_defaulted:,
      end_date:,
      end_date_source:,
      year_round_contributor: cols[:year_round] ? yes?(cells[cols[:year_round]]) : false,
      notes: cols[:notes] ? cells[cols[:notes]] : nil,
      parse_errors:
    )
  end

  def resolve_team(branch_raw, team_raw)
    if branch_raw&.casecmp?("council")
      council = @teams_by_id[Team::COUNCIL_CADRE]
      record_team_mapping("Council (by branch)", council)
      return council ? [council, nil] : [nil, team_raw || "Council"]
    end

    if team_raw.blank?
      record_team_mapping("(blank)", nil)
      return [nil, nil]
    end

    key = team_raw.downcase
    canonical = TEAM_TITLES[key]
    team = canonical ? @teams_by_title[canonical.downcase] : @teams_by_title[key]

    record_team_mapping(team_raw, team)
    team ? [team, nil] : [nil, canonical || team_raw]
  end

  def record_team_mapping(label, team)
    entry = @team_counts[label]
    entry[:team] = team
    entry[:count] += 1
  end

  def record_unmatched_handle(handle, year, has_email)
    entry = @handle_records[handle.downcase]
    entry[:handle] ||= handle
    entry[:years] << year
    entry[:has_email] ||= has_email
  end

  def resolve_role(cells, cols)
    if cols[:role]
      text = cells[cols[:role]].to_s.downcase.gsub(/\s*\/\s*/, "/")
      case text
      when "ops rep" then LeadershipMember::ROLE_OPS_REP
      when "consulting/emeritus" then LeadershipMember::ROLE_EMERITUS
      when "administrative" then LeadershipMember::ROLE_ADMIN
      when "member", "former member", "non-ranger member" then LeadershipMember::ROLE_MEMBER
      else LeadershipMember::ROLE_MEMBER
      end
    elsif cols[:ops_main] || cols[:emeritus]
      if cols[:ops_main] && yes?(cells[cols[:ops_main]])
        LeadershipMember::ROLE_OPS_REP
      elsif cols[:emeritus] && yes?(cells[cols[:emeritus]])
        LeadershipMember::ROLE_EMERITUS
      else
        LeadershipMember::ROLE_MEMBER
      end
    else
      LeadershipMember::ROLE_MEMBER
    end
  end

  def former_role?(cells, cols)
    cols[:role].present? && cells[cols[:role]].to_s.strip.casecmp?("former member")
  end

  def yes?(value)
    value.to_s.strip.casecmp?("yes")
  end

  def no?(value)
    value.to_s.strip.casecmp?("no")
  end

  def build_member(entry)
    member = LeadershipMember.new(
      year: entry.year,
      person: entry.person,
      handle: entry.handle,
      email: entry.email,
      team: entry.team,
      team_name: entry.team_name,
      role: entry.role,
      join_date: entry.join_date,
      start_date: entry.start_date,
      end_date: entry.end_date,
      year_round_contributor: entry.year_round_contributor,
      notes: entry.notes
    )
    member.audit_reason = AUDIT_REASON
    member
  end

  def resolve_join_dates(entries)
    max_year = LeadershipMember.current_season
    today = Current.today.to_date
    eligible = entries.select do |entry|
      entry.parse_errors.empty? && entry.year.between?(LeadershipMember::FIRST_YEAR, max_year)
    end
    earliest_year = eligible.map(&:year).min

    team_log_dates = load_team_log_join_dates(eligible)
    report = JoinDateReport.new(
      from_sheet: 0,
      from_team_log: 0,
      first_tab_default_only: 0,
      guard_count: 0,
      guard_rows: Hash.new { |hash, key| hash[key] = [] },
      fill_invalid_count: 0,
      fill_invalid_rows: Hash.new { |hash, key| hash[key] = [] }
    )

    eligible.group_by(&:seat_key).each_value do |seat_entries|
      earliest_row_start = seat_entries.filter_map(&:start_date).min
      sheet_date = seat_entries.filter_map do |entry|
        next unless entry.start_date
        next if entry.start_date_defaulted && entry.year == earliest_year
        next if earliest_row_start && entry.start_date > earliest_row_start

        entry.start_date
      end.min
      sample = seat_entries.first
      log_date = (team_log_dates[[sample.person.id, sample.team.id]]&.to_date if sample.person && sample.team)

      computed_date, source = choose_join_date(sheet_date, log_date)
      unless computed_date
        if seat_entries.any? { |entry| entry.start_date_defaulted && entry.year == earliest_year }
          report.first_tab_default_only += 1
        end
        next
      end

      seat_guard = join_date_guard_reason(computed_date, today)
      if seat_guard
        seat_entries.each { |entry| record_join_date_guard(report, entry.year, entry.row_number, seat_guard) }
        next
      end

      if source == :team_log
        report.from_team_log += 1
      else
        report.from_sheet += 1
      end

      seat_entries.each do |entry|
        if entry.start_date && computed_date > entry.start_date
          record_join_date_guard(report, entry.year, entry.row_number, "join date is after the event cycle start")
        else
          entry.join_date = computed_date
        end
      end
    end

    report
  end

  def load_team_log_join_dates(entries)
    person_ids = []
    team_ids = []
    entries.each do |entry|
      next unless entry.person && entry.team

      person_ids << entry.person.id
      team_ids << entry.team.id
    end
    person_ids.uniq!
    team_ids.uniq!
    return {} if person_ids.empty? || team_ids.empty?

    PersonTeamLog.where(person_id: person_ids, team_id: team_ids)
                 .group(:person_id, :team_id)
                 .minimum(:joined_on)
  end

  def choose_join_date(sheet_date, log_date)
    if log_date && (sheet_date.nil? || log_date < sheet_date)
      [log_date, :team_log]
    elsif sheet_date
      [sheet_date, :sheet]
    else
      [nil, nil]
    end
  end

  def join_date_guard_reason(date, today)
    if date < LeadershipMember::FIRST_DATE
      "join date is before #{LeadershipMember::FIRST_YEAR}"
    elsif date > today
      "join date is in the future"
    end
  end

  def record_join_date_guard(report, year, row_number, reason)
    report.guard_count += 1
    report.guard_rows[[year, reason]] << row_number
  end

  def record_join_date_fill_invalid(report, year, row_number, reason)
    report.fill_invalid_count += 1
    report.fill_invalid_rows[[year, reason]] << row_number
  end

  # Match existing rows on year, person (or handle) and team (or team_name)
  # only: end dates are recomputed on every run and can also be updated on the
  # ledger page, so a changed date must not create a duplicate row.
  def existing_ledger_rows(member)
    LeadershipMember.where(
      year: member.year,
      person_id: member.person_id,
      handle: member.handle,
      team_id: member.team_id,
      team_name: member.team_name
    ).to_a
  end

  # Fill blank join dates on existing rows without overwriting any existing
  # value or touching other columns; skip_end_date_cascade is set defensively
  # alongside the model's saved_change_to_end_date guard.
  def queue_join_date_fills(existing_rows, entry, summary, to_fill, planned_fill_ids, join_date_report)
    return unless entry.join_date

    existing_rows.each do |existing|
      next if existing.join_date.present?
      next unless planned_fill_ids.add?(existing.id)

      if existing.start_date && entry.join_date > existing.start_date
        record_join_date_guard(join_date_report, entry.year, entry.row_number, "join date is after the event cycle start")
        next
      end

      existing.join_date = entry.join_date
      existing.audit_reason = JOIN_DATE_AUDIT_REASON
      existing.skip_end_date_cascade = true
      unless existing.valid?
        record_join_date_fill_invalid(
          join_date_report, entry.year, entry.row_number, existing.errors.full_messages.join(" ")
        )
        next
      end
      to_fill << existing
      summary.join_dates_filled += 1
    end
  end

  def member_dedup_key(member)
    [
      member.year,
      member.person_id,
      member.handle&.downcase,
      member.team_id,
      member.team_name&.downcase,
      member.end_date
    ]
  end

  def duplicate_message(member)
    if member.end_date.blank?
      "#{member.name} is already a current member of this team in #{member.year}."
    else
      "#{member.name} already has a #{member.year} record on this team with that end date."
    end
  end

  def record_skip(summary, row_number, message)
    summary.skipped += 1
    summary.skip_reasons[message] << row_number
  end

  def format_report(summaries, entries, skipped_tabs, end_date_report, join_date_report)
    lines = []
    lines << if @commit
               "SAVED"
             else
               "DRY RUN (nothing saved; run again with COMMIT=1 to save)"
             end

    action_label = @commit ? "imported" : "would be imported"
    fill_label = @commit ? "filled" : "would be filled"
    summaries.each do |summary|
      line = "#{summary.year}: #{summary.read} read, #{summary.imported} #{action_label}, " \
             "#{summary.already} already in the ledger, #{summary.skipped} skipped, " \
             "#{summary.without_handle} rows without a handle"
      if summary.join_dates_filled.positive?
        join_word = summary.join_dates_filled == 1 ? "join date" : "join dates"
        line = "#{line}, #{summary.join_dates_filled} #{join_word} #{fill_label} on existing rows"
      end
      lines << line
    end

    lines << ""
    join_summary = "Join dates: #{join_date_report.from_sheet} seats from spreadsheet, " \
                   "#{join_date_report.from_team_log} from team log, " \
                   "#{join_date_report.guard_count} rows left blank by guard"
    if join_date_report.fill_invalid_count.positive?
      join_summary = "#{join_summary}, #{join_date_report.fill_invalid_count} existing rows not filled (invalid)"
    end
    lines << join_summary
    default_word = join_date_report.first_tab_default_only == 1 ? "seat" : "seats"
    lines << "  #{join_date_report.first_tab_default_only} #{default_word} left without a join date " \
             "(only the first tab's default start)"
    guard_lines = format_guard_lines(join_date_report.guard_rows)
    if guard_lines.any?
      lines << "Join dates left blank:"
      lines.concat(guard_lines)
    end
    fill_invalid_lines = format_guard_lines(join_date_report.fill_invalid_rows)
    if fill_invalid_lines.any?
      lines << "Join dates not filled (existing row does not pass validation):"
      lines.concat(fill_invalid_lines)
    end

    skipped_lines = format_skipped_lines(summaries)
    if skipped_lines.any?
      lines << ""
      lines << "Skipped rows:"
      lines.concat(skipped_lines)
    end

    if @not_confirmed_rows.any?
      lines << ""
      lines << "Not confirmed (skipped):"
      @not_confirmed_rows.each { |line| lines << "  #{line}" }
    end

    if end_date_report.former_without_end_date.any?
      lines << ""
      lines << "Former members without an end date (closed October 31; enter the real date in the ledger):"
      end_date_report.former_without_end_date.each { |line| lines << "  #{line}" }
    end

    if end_date_report.left_open_before_start.any?
      lines << ""
      lines << "Left open:"
      end_date_report.left_open_before_start.each { |line| lines << "  #{line}" }
    end

    lines << ""
    lines << "Teams:"
    @team_counts.sort_by { |label, _| label.downcase }.each do |label, info|
      target = info[:team] ? "#{info[:team].title} (id #{info[:team].id})" : "typed name"
      row_word = info[:count] == 1 ? "row" : "rows"
      lines << "  #{label} -> #{target} (#{info[:count]} #{row_word})"
    end

    lines << ""
    lines << "No Clubhouse account (saved as a handle):"
    if @handle_records.empty?
      lines << "  (none)"
    else
      @handle_records.values.sort_by { |item| item[:handle].downcase }.each do |item|
        tabs = item[:years].to_a.sort.join(", ")
        email_note = item[:has_email] ? "email found" : "no email"
        lines << "  #{item[:handle]} (#{tabs}; #{email_note})"
      end
    end

    typed = entries.count { |entry| entry.end_date_source == :typed }
    inferred = entries.count { |entry| entry.end_date_source == :inferred }
    copied = entries.count { |entry| entry.end_date_source == :copied }
    lines << ""
    lines << "End dates: #{typed} typed in sheet, #{inferred} inferred (Oct 31), #{copied} copied to earlier rows"
    end_date_report.gaps.each { |gap| lines << "  #{gap}" }

    lines << ""
    lines << "Tabs skipped: #{skipped_tabs.empty? ? "none" : skipped_tabs.join(", ")}"

    lines.join("\n")
  end

  def format_skipped_lines(summaries)
    lines = []
    summaries.each do |summary|
      summary.skip_reasons.each do |message, row_numbers|
        count = row_numbers.size
        row_word = count == 1 ? "row" : "rows"
        range_label = count == 1 ? "row" : "rows"
        lines << "  #{summary.year}: #{count} #{row_word}: #{message} (#{range_label} #{format_row_ranges(row_numbers)})"
      end
    end
    lines
  end

  def format_guard_lines(guard_rows)
    guard_rows.sort_by { |(year, reason), _| [year, reason] }.map do |(year, reason), row_numbers|
      count = row_numbers.size
      row_word = count == 1 ? "row" : "rows"
      range_label = count == 1 ? "row" : "rows"
      "  #{year}: #{count} #{row_word}: #{reason} (#{range_label} #{format_row_ranges(row_numbers)})"
    end
  end

  def format_row_ranges(numbers)
    sorted = numbers.sort.uniq
    ranges = []
    sorted.each do |num|
      if ranges.any? && ranges.last[1] + 1 == num
        ranges.last[1] = num
      else
        ranges << [num, num]
      end
    end
    ranges.map { |start_num, end_num| start_num == end_num ? start_num.to_s : "#{start_num}-#{end_num}" }.join(", ")
  end
end
