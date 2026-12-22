# frozen_string_literal: true

# Helper names are one shared pool across the whole app, so everything here is
# prefixed with location_map_.
module People::LocationMapHelper
  def location_map_country_options(countries)
    countries
      .map { |code| [PeopleLocationMapReport.country_label(code), code] }
      .sort_by { |label, _code| ActiveSupport::Inflector.transliterate(label).downcase }
  end

  def location_map_has_regions?(country)
    country.present? && PeopleLocationMapReport::REGIONS.key?(country)
  end

  def location_map_region_options(country)
    return [] unless location_map_has_regions?(country)

    PeopleLocationMapReport::REGIONS[country].keys.map { |name| [name, name] }
  end

  def location_map_has_states?(country)
    country.present? && CountryStateHelper::STATES_BY_COUNTRY.key?(country.to_sym)
  end

  def location_map_state_options(country)
    return [] unless location_map_has_states?(country)

    CountryStateHelper::STATES_BY_COUNTRY[country.to_sym]
  end

  def location_map_state_heading(country)
    CountryStateHelper::STATE_LABELS[country.to_sym] || "State"
  end

  def location_map_state_name(country, state)
    options = CountryStateHelper::STATES_BY_COUNTRY[country.to_sym]
    options&.find { |_name, code| code == state }&.first || state
  end

  def location_map_within_options
    PeopleLocationMapReport::WITHIN_OPTIONS.map { |miles| ["Within #{miles} Miles", miles] }
  end

  def location_map_years_label(years)
    years == PeopleLocationMapReport::MAX_YEARS ? "#{years}+" : years.to_s
  end

  def location_map_years_options
    PeopleLocationMapReport::YEARS_OPTIONS.map { |years| [location_map_years_label(years), years] }
  end

  # The query for a link on the page: the filters in force, less the ones at
  # their default, so a link never spells out what the page does anyway.
  # Filters is already consistent (no region without a country, none beside a
  # state), so an override only has to name what it takes away.
  def location_map_query(filters, **overrides)
    values = filters.to_h.merge(overrides)
    values[:within] = nil if values[:within] == PeopleLocationMapReport::DEFAULT_WITHIN
    values[:statuses] = nil if values[:statuses] == PeopleLocationMapReport::DEFAULT_STATUSES

    params = values.compact_blank
    params.empty? ? {} : { filter: params }
  end

  # One removable chip per filter in force, and one per checked status, the
  # default included. The distance always shows, but at its default there is
  # nothing to remove it to, so that chip has no url. Removing Country drops
  # Region and State too since neither applies without a country, and removing
  # Training drops its year and result for the same reason.
  def location_map_chips(filters, trainings)
    chips = []

    if filters.country
      chips << {
        label: "Country: #{PeopleLocationMapReport.country_label(filters.country)}",
        url: people_location_map_path(**location_map_query(filters, country: nil, region: nil, state: nil))
      }
    end

    if filters.region
      chips << {
        label: "Region: #{filters.region}",
        url: people_location_map_path(**location_map_query(filters, region: nil))
      }
    end

    if filters.state
      chips << {
        label: "#{location_map_state_heading(filters.country)}: #{location_map_state_name(filters.country, filters.state)}",
        url: people_location_map_path(**location_map_query(filters, state: nil))
      }
    end

    default_within = PeopleLocationMapReport::DEFAULT_WITHIN
    chips << {
      label: "Within #{filters.within} Miles",
      url: (people_location_map_path(**location_map_query(filters, within: default_within)) if filters.within != default_within)
    }

    if filters.years
      chips << {
        label: "Years of Rangering: #{location_map_years_label(filters.years)}",
        url: people_location_map_path(**location_map_query(filters, years: nil))
      }
    end

    if filters.training
      chips << {
        label: "Training: #{trainings.rassoc(filters.training).first} (#{filters.training_year})",
        url: people_location_map_path(**location_map_query(filters, training: nil, training_year: nil, training_result: nil))
      }
    end

    if filters.training_result
      chips << {
        label: "Training Result: #{PeopleLocationMapReport::TRAINING_RESULTS[filters.training_result]}",
        url: people_location_map_path(**location_map_query(filters, training_result: nil))
      }
    end

    # Every status checked narrows nothing, so it draws no chip. Removing the
    # last chip asks for them all: no statuses in the URL means the default,
    # which would put the chip straight back.
    unless filters.statuses == Person::ALL_STATUSES
      filters.statuses.each do |status|
        remaining = (filters.statuses - [status]).presence || Person::ALL_STATUSES
        chips << {
          label: "Status: #{status}",
          url: people_location_map_path(**location_map_query(filters, statuses: remaining))
        }
      end
    end

    chips
  end

  def location_map_count_line(result)
    mapped = pluralize(number_with_delimiter(result.mapped), "mapped person")
    areas = pluralize(number_with_delimiter(result.areas.size), "area")
    line = "#{mapped} in #{areas}"
    return line unless result.unmapped.positive?

    verb = result.unmapped == 1 ? "has" : "have"
    "#{line} (#{number_with_delimiter(result.unmapped)} more #{verb} no map position yet)"
  end

  # Serializes clustered areas for the Stimulus map controller. Keeps only the
  # label, count, and rounded cell centre so nothing else reaches the DOM.
  def location_map_areas_data(areas)
    areas.map do |area|
      {
        label: area.label,
        count: area.count,
        lat: area.latitude,
        lng: area.longitude
      }
    end
  end
end
