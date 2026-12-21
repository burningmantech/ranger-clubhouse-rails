# frozen_string_literal: true

# Where people are clustered geographically, grouped into nearby areas from
# person.latitude and person.longitude so trainers and planners can see where
# people are concentrated inside a state or across state lines.
#
# Each area's position is the centre of its seed 0.1-degree cell, never an
# average and never a person's exact coordinate, so no home address leaves the
# server.
class PeopleLocationMapReport
  WITHIN_OPTIONS = [10, 25, 50, 100].freeze   # miles
  DEFAULT_WITHIN = 50
  # Ordered to match Person::ALL_STATUSES so submitting the default checkboxes
  # produces the exact same array as omitting the status filter.
  DEFAULT_STATUSES = (Person::ALL_STATUSES & Person::TRAINING_STATUSES).freeze
  # A cell is 0.1 degree on a side: coordinates rounded to this many decimals.
  CELL_PRECISION = 1
  EARTH_RADIUS_MILES = 3958.8
  RAD_PER_DEG = Math::PI / 180.0
  MILES_PER_LAT_DEGREE = EARTH_RADIUS_MILES * RAD_PER_DEG

  # US Census Bureau divisions and Canadian regions. No other country defines
  # regions here.
  REGIONS = {
    "US" => {
      "New England" => %w[CT ME MA NH RI VT].freeze,
      "Middle Atlantic" => %w[NJ NY PA].freeze,
      "East North Central" => %w[IL IN MI OH WI].freeze,
      "West North Central" => %w[IA KS MN MO NE ND SD].freeze,
      "South Atlantic" => %w[DE DC FL GA MD NC SC VA WV].freeze,
      "East South Central" => %w[AL KY MS TN].freeze,
      "West South Central" => %w[AR LA OK TX].freeze,
      "Mountain" => %w[AZ CO ID MT NV NM UT WY].freeze,
      "Pacific" => %w[AK CA HI OR WA].freeze
    }.freeze,
    "CA" => {
      "West Coast" => %w[BC].freeze,
      "Prairies" => %w[AB SK MB].freeze,
      "Central" => %w[ON QC].freeze,
      "Atlantic" => %w[NB NS PE NL].freeze,
      "North" => %w[YT NT NU].freeze
    }.freeze
  }.freeze

  STATE_CODES_BY_COUNTRY = CountryStateHelper::STATES_BY_COUNTRY
                           .transform_keys(&:to_s)
                           .transform_values { |options| options.map(&:last).freeze }
                           .freeze

  NO_PLACE_LABEL = "Place not on file"

  Area    = Data.define(:label, :count, :latitude, :longitude)
  Filters = Data.define(:country, :region, :state, :statuses, :within)
  Result  = Data.define(:areas, :mapped, :unmapped)

  Cell = Data.define(:latitude, :longitude, :people) do
    def count = people.size
  end
  private_constant :Cell

  # Distinct non-blank country codes currently stored on person records.
  def self.countries
    Person.where.not(country: [nil, ""]).distinct.pluck(:country).compact_blank.sort
  end

  # The single place raw filter parameters are normalized. Every caller — the
  # query, the form, the chips, and the CSV link — reads the returned Filters so
  # nothing can claim a filter the query did not apply.
  #
  # +for_country+ names the country the form's Region and State selects were
  # drawn for. When the user changes Country, those selects still submit the
  # previous country's choice; drop both so shared codes like WA (US/AU) or NT
  # (CA/AU) never carry across countries.
  def self.filters(country: nil, region: nil, state: nil, statuses: nil, within: nil, for_country: nil)
    normalized_country = normalize_country(country)
    country_changed = for_country.is_a?(String) && for_country.present? && for_country != normalized_country

    # A valid state wins over a region so no chip or link carries a region that
    # the state filter already replaced.
    normalized_state = country_changed ? nil : normalize_state(state, normalized_country)
    normalized_region = country_changed || normalized_state ? nil : normalize_region(region, normalized_country)

    Filters.new(
      country: normalized_country,
      region: normalized_region,
      state: normalized_state,
      statuses: normalize_statuses(statuses),
      within: normalize_within(within)
    )
  end

  # Groups people matching +filters+ into geographic areas ordered largest first.
  def self.execute(filters)
    scope = scoped_people(filters)
    unmapped = scope.where(latitude: nil).count
    rows = scope.where.not(latitude: nil).pluck(:latitude, :longitude, :city, :state, :country)
    mapped = rows.size

    return Result.new(areas: [], mapped: 0, unmapped:) if mapped.zero?

    cells = build_cells(rows)
    areas = cluster_cells(cells, filters.within, filters.country)
    areas.sort_by! { |area| [-area.count, area.label] }

    Result.new(areas:, mapped:, unmapped:)
  end

  def self.normalize_country(country)
    return nil unless country.is_a?(String) && country.present?

    countries.include?(country) ? country : nil
  end
  private_class_method :normalize_country

  def self.normalize_state(state, country)
    return nil unless country && state.is_a?(String) && state.present?

    STATE_CODES_BY_COUNTRY[country]&.include?(state) ? state : nil
  end
  private_class_method :normalize_state

  def self.normalize_region(region, country)
    return nil unless country && region.is_a?(String) && region.present?

    REGIONS[country]&.key?(region) ? region : nil
  end
  private_class_method :normalize_region

  def self.normalize_statuses(statuses)
    selected = statuses.is_a?(Array) ? Person::ALL_STATUSES & statuses.grep(String) : []
    selected.empty? ? DEFAULT_STATUSES : selected
  end
  private_class_method :normalize_statuses

  # Arrives as a String from the form; anything that is not one of the options
  # as written is the default.
  def self.normalize_within(within)
    WITHIN_OPTIONS.find { |miles| miles.to_s == within.to_s } || DEFAULT_WITHIN
  end
  private_class_method :normalize_within

  def self.scoped_people(filters)
    scope = Person.where(status: filters.statuses)
    scope = scope.where(country: filters.country) if filters.country

    if filters.state
      scope = scope.where(state: filters.state)
    elsif filters.region
      states = REGIONS.dig(filters.country, filters.region)
      scope = scope.where(state: states) if states
    end

    scope
  end
  private_class_method :scoped_people

  def self.build_cells(rows)
    buckets = Hash.new { |hash, key| hash[key] = [] }

    rows.each do |latitude, longitude, city, state, country|
      # + 0.0 normalizes IEEE 754 -0.0 to 0.0 so coordinates near the equator or
      # prime meridian never print as -0.0.
      cell_lat = latitude.to_f.round(CELL_PRECISION) + 0.0
      cell_lng = longitude.to_f.round(CELL_PRECISION) + 0.0
      buckets[[cell_lat, cell_lng]] << [city.to_s.strip, state.to_s.strip, country.to_s.strip]
    end

    cells = buckets.map { |(latitude, longitude), people| Cell.new(latitude:, longitude:, people:) }
    cells.sort_by! { |cell| [-cell.count, cell.latitude, cell.longitude] }
    cells
  end
  private_class_method :build_cells

  def self.cluster_cells(cells, within, country_filter)
    claimed = Array.new(cells.size, false)
    max_lat_delta = (within / MILES_PER_LAT_DEGREE) + 1e-9
    areas = []

    cells.each_with_index do |seed, index|
      next if claimed[index]

      claimed[index] = true
      cluster_people = seed.people.dup

      ((index + 1)...cells.size).each do |other_index|
        next if claimed[other_index]

        other = cells[other_index]
        # Skip the trigonometry whenever latitude alone puts the cell out of reach.
        next if (other.latitude - seed.latitude).abs > max_lat_delta
        next if haversine_miles(seed.latitude, seed.longitude, other.latitude, other.longitude) > within

        claimed[other_index] = true
        cluster_people.concat(other.people)
      end

      areas << Area.new(
        label: area_label(cluster_people, country_filter),
        count: cluster_people.size,
        latitude: seed.latitude,
        longitude: seed.longitude
      )
    end

    areas
  end
  private_class_method :cluster_cells

  def self.haversine_miles(lat1, lng1, lat2, lng2)
    dlat = (lat2 - lat1) * RAD_PER_DEG
    dlng = (lng2 - lng1) * RAD_PER_DEG
    a = (Math.sin(dlat / 2.0)**2) +
        (Math.cos(lat1 * RAD_PER_DEG) * Math.cos(lat2 * RAD_PER_DEG) * (Math.sin(dlng / 2.0)**2))
    a = a.clamp(0.0, 1.0)
    2.0 * EARTH_RADIUS_MILES * Math.atan2(Math.sqrt(a), Math.sqrt(1.0 - a))
  end
  private_class_method :haversine_miles

  def self.area_label(people, country_filter)
    named = people.select { |city, state, _country| city.present? || state.present? }

    if named.any?
      groups = named.group_by { |city, state, _country| [city.downcase, state.downcase] }
      _key, winners = groups.min_by { |key, entries| [-entries.size, key] }
      city, state = most_common_value(winners.map { |c, s, _| [c, s] })
      parts = [city, state].compact_blank

      if country_filter.nil?
        country_name = country_label(most_common_country(winners) || most_common_country(people))
        parts << country_name if country_name
      end

      parts.join(", ")
    else
      country_label(most_common_country(people)) || NO_PLACE_LABEL
    end
  end
  private_class_method :area_label

  def self.most_common_country(people)
    codes = people.filter_map { |_city, _state, country| country.presence }
    return nil if codes.empty?

    most_common_value(codes)
  end
  private_class_method :most_common_country

  def self.most_common_value(values)
    values.tally.min_by { |value, count| [-count, value] }.first
  end
  private_class_method :most_common_value

  # The country as a reader would say it. Blank is nil rather than the country
  # picker's "Choose Country" prompt, which is what a blank code is labelled there.
  def self.country_label(code)
    return nil if code.blank?

    CountryStateHelper::COUNTRY_LABELS[code].presence || code
  end
end
