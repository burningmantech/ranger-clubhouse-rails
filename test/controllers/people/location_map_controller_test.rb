# frozen_string_literal: true

require "test_helper"

class People::LocationMapControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include ReportCardTestHelper
  include TimesheetAdminTestHelper # ensure_role / grant_role

  setup do
    Rails.cache.clear
    Current.reset
    Person.update_all(latitude: nil, longitude: nil, geocoding_status: Person::GEOCODING_NONE)
    Setting.where(name: [
      Setting::GOOGLE_MAPS_BROWSER_KEY,
      Setting::GOOGLE_MAPS_MAP_ID,
      Setting::GOOGLE_GEOCODING_API
    ]).delete_all

    ensure_role(Role::ADMIN, "Admin")
    ensure_role(Role::TRAINING_INTERFACE, "Trainer")
    ensure_role(Role::VC_INTERFACE, "VC")
    ensure_role(Role::MENTOR_INTERFACE, "Mentor")

    @admin = person(:active_ranger)
    @trainer = person(:echelon_ranger)
    @vc = person(:auditor_ranger)
    @mentor = person(:bonked_ranger)
    @outsider = person(:inactive_ranger)

    grant_role(@admin, Role::ADMIN)
    grant_role(@trainer, Role::TRAINING_INTERFACE)
    grant_role(@vc, Role::VC_INTERFACE)
    grant_role(@mentor, Role::MENTOR_INTERFACE)

    @second = person(:ranger_with_custom_gender)
    @third = person(:plate_collision_ranger)
    @retired = person(:retired_ranger)

    place(@admin, country: "US", state: "NV", city: "Reno", lat: 39.529633, lng: -119.813803)
    place(@second, country: "US", state: "CA", city: "San Francisco", lat: 37.774929, lng: -122.419416)
    place(@third, country: "US", state: "CA", city: "Oakland", lat: 37.804364, lng: -122.271114)
    place(@retired, country: "CA", state: "BC", city: "Vancouver", lat: 49.282729, lng: -123.120738)

    sign_in_as(@admin)
  end

  teardown do
    Current.reset
    Rails.cache.clear
  end

  # Everyone placed is active, the page's default filter, unless a test names
  # another status.
  def place(subject, country:, state: "", city: "", lat: nil, lng: nil, status: Person::ACTIVE)
    subject.update!(country:, state:, city:)
    subject.update_column(:status, status)
    if lat && lng
      subject.update_columns(latitude: lat, longitude: lng,
                             geocoding_status: Person::GEOCODING_SUCCESS)
    end
  end

  def set_setting(name, value)
    row = Setting.find_by(name:)
    if row
      row.update!(value:)
    else
      Setting.create!(name:, value:)
    end
    Rails.cache.clear
  end

  # The filter[...] parameters a chip's link carries.
  def chip_filter(chip)
    Rack::Utils.parse_nested_query(URI(chip["href"]).query)["filter"]
  end

  def chip_labels
    css_select("a[aria-label^='Remove filter:']").map { |chip| chip["aria-label"] }
  end

  # Active is the one filter to remove, and the distance is stated without a
  # remove link.
  def assert_only_default_chip
    assert_equal ["Remove filter: Status: active"], chip_labels
    assert_select "#people-location-map-filters span", text: "Within 50 Miles", count: 1
  end

  # ---------------------------------------------------------------- access

  test "a reader with none of the roles is turned away" do
    sign_in_as(@outsider)
    get people_location_map_path

    assert_redirected_to me_root_path
  end

  # They cannot open People by Location, so the page must not send them there.
  test "an ART trainer reaches the report and its CSV without the link to People by Location" do
    role_id = Role::ART_TRAINER_BASE | Position::GREEN_DOT_TRAINING
    ensure_role(role_id, "ART Green Dot Interface")
    grant_role(@outsider, role_id)
    sign_in_as(@outsider)

    get people_location_map_path
    assert_response :success
    assert_report_card
    assert_select "a[href='#{people_by_location_path}']", count: 0

    get people_location_map_path(format: :csv)
    assert_response :success
  end

  test "a seasonal trainer reaches neither the report nor who is in an area" do
    grant_seasonal_trainer(@outsider)
    sign_in_as(@outsider)

    [people_location_map_path, people_location_map_path(format: :csv), people_location_map_area_path].each do |path|
      get path
      assert_redirected_to me_root_path, "#{path} opened"
    end
  end

  test "a seasonal trainer who is an ART trainer reaches the counts, not the people" do
    role_id = Role::ART_TRAINER_BASE | Position::GREEN_DOT_TRAINING
    ensure_role(role_id, "ART Green Dot Interface")
    grant_role(@outsider, role_id)
    grant_seasonal_trainer(@outsider)
    sign_in_as(@outsider)

    get people_location_map_path
    assert_response :success
    assert_select "a[href='#{people_by_location_path}']", count: 0

    get people_location_map_area_path
    assert_redirected_to me_root_path
  end

  test "another permission composed from an ART does not open the report" do
    role_id = Role::SURVEY_MANAGEMENT_BASE | Position::GREEN_DOT_TRAINING
    ensure_role(role_id, "ART Green Dot Survey Mgmt")
    grant_role(@outsider, role_id)
    sign_in_as(@outsider)

    get people_location_map_path
    assert_redirected_to me_root_path
  end

  test "admin, mentor, trainer, and VC can each reach the report" do
    [@admin, @mentor, @trainer, @vc].each do |reader|
      sign_in_as(reader)
      get people_location_map_path

      assert_response :success
    end
  end

  # ---------------------------------------------------------------- default page

  test "default page counts active people only, with a count line, card, and the active chip" do
    place(@outsider, country: "GB", city: "London", lat: 51.51, lng: -0.13, status: Person::INACTIVE)
    [@vc, @mentor].each { |unmapped| place(unmapped, country: "US", state: "NV", city: "Elko") }

    get people_location_map_path

    assert_response :success
    assert_select "h1", text: "People Location Map"
    assert_select "table thead th", text: "Area"
    assert_select "table thead th", text: "People"
    assert_select "table tbody tr", count: 3
    assert_select "table tbody th", text: "Oakland, CA, United States"
    assert_select "table tbody th", text: "Reno, NV, United States"
    assert_select "table tbody th", text: "Vancouver, BC, Canada"

    assert_includes response.body, "4 mapped people in 3 areas (2 more have no map position yet)"

    assert_only_default_chip
    assert_equal ["active"], css_select("input[name='filter[statuses][]'][checked]").map { |box| box["value"] }
    assert_select "a[href*='.csv']", count: 1

    # No privacy notice: this page shows no contact information.
    assert_not_includes response.body, "home addresses"

    assert_report_card
    statuses_answer = card_answer("Which statuses are counted?")
    assert_includes statuses_answer, "counts active accounts"
    assert_includes statuses_answer, "Removing every status chip, or choosing Clear All Filters, counts every status."
    assert_select "#location-map-status-help",
                  text: "Unchecking every box goes back to active. Removing every status chip shows all statuses."
    assert_includes card_answer("How are areas formed and named?"), "the city most of its people live in"
    assert_includes card_answer("How exact is the map?"), "nearest few miles"
    assert_includes card_answer("How exact is the map?"), "never on anyone's address"
    assert_includes card_answer("Why does someone have no map position yet?"), "matched"
    assert_includes card_answer("Why can a state or region filter miss people?"), "as typed"
    assert_select "dialog#page-about dd a[href='#{people_by_location_path}']", text: "People by Location"
  end

  test "count line omits unmapped clause when everyone in scope is mapped and uses singulars" do
    get people_location_map_path(filter: { country: "CA" })

    assert_response :success
    assert_includes response.body, "1 mapped person in 1 area"
    assert_not_includes response.body, "no map position yet)"

    # Adding one unmapped person in Canada exercises singular "1 more has".
    place(@outsider, country: "CA", state: "ON", city: "Toronto", lat: nil, lng: nil)
    get people_location_map_path(filter: { country: "CA" })

    assert_response :success
    assert_includes response.body, "1 mapped person in 1 area (1 more has no map position yet)"
  end

  test "HTML page holds no coordinate with more than one decimal" do
    get people_location_map_path

    assert_response :success
    assert_not_includes response.body, "39.52"
    assert_not_includes response.body, "-119.81"
    assert_not_includes response.body, "37.77"
    assert_not_includes response.body, "-122.41"
    assert_not_includes response.body, "49.28"
    assert_not_includes response.body, "-123.12"
  end

  # ---------------------------------------------------------------- invalid inputs

  test "malformed top-level filter shapes render the default page cleanly" do
    ["?filter=x", "?filter[]=x", "?filter"].each do |query|
      get "#{people_location_map_path}#{query}"

      assert_response :success
      assert_only_default_chip
      assert_select "table tbody tr", count: 3
    end
  end

  test "unknown, blank, or hash country yields no country filter" do
    [
      "#{people_location_map_path}?filter[country]=ZZ",
      "#{people_location_map_path}?filter[country]=",
      "#{people_location_map_path}?filter[country][a]=b"
    ].each do |url|
      get url

      assert_response :success
      assert_select "a[aria-label^='Remove filter: Country:']", count: 0
      assert_select "table tbody tr", count: 3
    end
  end

  test "region or state without a valid country is ignored" do
    get people_location_map_path(filter: { region: "Pacific" })
    assert_response :success
    assert_only_default_chip
    assert_select "table tbody tr", count: 3

    get people_location_map_path(filter: { state: "WA" })
    assert_response :success
    assert_only_default_chip
    assert_select "table tbody tr", count: 3
  end

  test "unknown region or state for a valid country is ignored" do
    get people_location_map_path(filter: { country: "US", region: "Atlantis" })
    assert_response :success
    assert_select "a[aria-label='Remove filter: Country: United States']", count: 1
    assert_select "a[aria-label^='Remove filter: Region:']", count: 0

    get people_location_map_path(filter: { country: "US", state: "XX" })
    assert_response :success
    assert_select "a[aria-label='Remove filter: Country: United States']", count: 1
    assert_select "a[aria-label^='Remove filter: State:']", count: 0
  end

  test "valid state together with region drops region from chips and links" do
    get people_location_map_path(filter: { country: "US", region: "Pacific", state: "NV" })

    assert_response :success
    assert_select "a[aria-label='Remove filter: State: Nevada']", count: 1
    assert_select "a[aria-label^='Remove filter: Region:']", count: 0
    assert_select "a[href*='region']", count: 0
    assert_select "table tbody tr", count: 1
    assert_select "table tbody th", text: "Reno, NV"
  end

  test "scalar, empty, or all-unknown statuses fall back to active" do
    [
      "#{people_location_map_path}?filter[statuses]=retired",
      "#{people_location_map_path}?filter[statuses][]=",
      "#{people_location_map_path}?filter[statuses][]=bogus",
      "#{people_location_map_path}?filter[statuses][a]=b"
    ].each do |url|
      get url

      assert_response :success
      assert_only_default_chip
      assert_select "table tbody tr", count: 3
    end
  end

  test "unknown statuses among valid ones are dropped and rendered in ALL_STATUSES order" do
    get "#{people_location_map_path}?filter[statuses][]=retired&filter[statuses][]=bogus&filter[statuses][]=active"

    assert_response :success
    assert_equal ["Remove filter: Status: active", "Remove filter: Status: retired"], chip_labels
  end

  test "invalid within value falls back to 50, stated with no remove link" do
    [
      "#{people_location_map_path}?filter[within]=999",
      "#{people_location_map_path}?filter[within]=abc",
      "#{people_location_map_path}?filter[within][a]=10"
    ].each do |url|
      get url

      assert_response :success
      assert_only_default_chip
    end
  end

  # ---------------------------------------------------------------- chips

  test "chips remove only their own filter, and country drops region and state" do
    get people_location_map_path(filter: {
      country: "US",
      region: "Pacific",
      within: "25",
      statuses: ["retired", "active"]
    })

    assert_response :success

    country_chip = assert_select("a[aria-label='Remove filter: Country: United States']").first
    region_chip = assert_select("a[aria-label='Remove filter: Region: Pacific']").first
    within_chip = assert_select("a[aria-label='Remove filter: Within 25 Miles']").first
    active_chip = assert_select("a[aria-label='Remove filter: Status: active']").first
    retired_chip = assert_select("a[aria-label='Remove filter: Status: retired']").first

    # Removing Country drops country and region while keeping within and statuses.
    assert_not_includes country_chip["href"], "country"
    assert_not_includes country_chip["href"], "region"
    assert_includes country_chip["href"], "within"
    assert_includes country_chip["href"], "statuses"

    # Removing Region keeps country, within, and statuses.
    assert_includes region_chip["href"], "country"
    assert_not_includes region_chip["href"], "region"
    assert_includes region_chip["href"], "within"
    assert_includes region_chip["href"], "statuses"

    # Removing Within keeps country, region, and statuses.
    assert_includes within_chip["href"], "country"
    assert_includes within_chip["href"], "region"
    assert_not_includes within_chip["href"], "within"
    assert_includes within_chip["href"], "statuses"

    # Removing one status keeps the other, and country, region, and within.
    others = { "country" => "US", "region" => "Pacific", "within" => "25" }
    assert_equal others.merge("statuses" => ["retired"]), chip_filter(active_chip)
    # Active alone is the default, so the link leaves statuses out.
    assert_equal others, chip_filter(retired_chip)
  end

  test "removing the last status chip or clearing all filters shows every status with no chips" do
    place(@outsider, country: "GB", city: "London", lat: 51.51, lng: -0.13, status: Person::DECEASED)
    get people_location_map_path

    links = [assert_select("a[aria-label='Remove filter: Status: active']").first["href"],
             assert_select("a", text: "Clear All Filters").first["href"]]
    links.each do |href|
      get href

      assert_response :success
      assert_empty chip_labels
      assert_select "a", text: "Clear All Filters", count: 0
      assert_select "table tbody th", text: "London, United Kingdom"
    end
  end

  test "years, training, and result each draw a chip, and removing training drops its year and result" do
    position = Position.create!(id: Position::TRAINING, title: "Training", type: Position::TYPE_TRAINING, active: true)
    slot = Slot.create!(position:, max: 10, active: true, description: "Bright Eyes",
                        begins: Time.zone.local(Current.year, 5, 10, 9), ends: Time.zone.local(Current.year, 5, 10, 17))
    PersonSlot.create!(person: @second, slot:)
    TraineeStatus.create!(person: @second, slot:, status: TraineeStatus::STATUS_PASSED)
    @second.update_column(:years_as_ranger, (2008..2019).to_a)

    get people_location_map_path(filter: { years: "10", training: position.id, training_result: "completed" })

    assert_response :success
    assert_equal ["San Francisco, CA, United States"], css_select("table tbody th").map { |cell| cell.text.strip }

    year = Current.year.to_s
    training = { "training" => position.id.to_s, "training_year" => year }
    links = css_select("a[aria-label^='Remove filter:']").to_h { |chip| [chip["aria-label"], chip_filter(chip)] }
    assert_equal training.merge("training_result" => "completed"), links["Remove filter: Years of Rangering: 10+"]
    assert_equal({ "years" => "10" }, links["Remove filter: Training: In-Person Training (#{year})"])
    assert_equal training.merge("years" => "10"), links["Remove filter: Training Result: Completed"]

    csv = css_select("a[href*='.csv']").first
    assert_equal training.merge("years" => "10", "training_result" => "completed"), chip_filter(csv)

    assert_select "select[name='filter[years]'] option[selected]", text: "10+"
    assert_select "select[name='filter[training]'] option[selected]", text: "In-Person Training"
    assert_select "select[name='filter[training_year]'] option[selected]", text: year
    assert_select "select[name='filter[training_result]'] option[selected]", text: "Completed"
  end

  test "zero years of rangering is a filter, not a blank" do
    @second.update_column(:years_as_ranger, [])
    [@admin, @third, @retired].each { |ranger| ranger.update_column(:years_as_ranger, [2024]) }

    get people_location_map_path(filter: { years: "0" })

    assert_equal ["San Francisco, CA, United States"], css_select("table tbody th").map { |cell| cell.text.strip }
    assert_equal ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10+"],
                 css_select("select[name='filter[years]'] option").map(&:text).drop(1)
    assert_equal({ "years" => "0" }, chip_filter(css_select("a[href*='.csv']").first))
  end

  test "state chip uses the country's state heading and name" do
    get people_location_map_path(filter: { country: "CA", state: "BC" })

    assert_response :success
    assert_select "a[aria-label='Remove filter: Province: British Columbia']", count: 1
  end

  # ---------------------------------------------------------------- selects

  test "region and state selects appear only for countries that have them" do
    place(@outsider, country: "AU", state: "WA", city: "Perth", lat: -31.95, lng: 115.86)
    place(@vc, country: "GB", state: "", city: "London", lat: 51.51, lng: -0.13)

    # No country: neither region nor state select.
    get people_location_map_path
    assert_select "select[name='filter[country]']", count: 1
    assert_select "select[name='filter[region]']", count: 0
    assert_select "select[name='filter[state]']", count: 0

    # US: both region and state selects.
    get people_location_map_path(filter: { country: "US" })
    assert_select "select[name='filter[region]']", count: 1
    assert_select "select[name='filter[state]']", count: 1
    assert_select "label", text: "State"

    # CA: both region and province selects.
    get people_location_map_path(filter: { country: "CA" })
    assert_select "select[name='filter[region]']", count: 1
    assert_select "select[name='filter[state]']", count: 1
    assert_select "label", text: "Province"

    # AU: state select only, no region select.
    get people_location_map_path(filter: { country: "AU" })
    assert_select "select[name='filter[region]']", count: 0
    assert_select "select[name='filter[state]']", count: 1
    assert_select "label", text: "State/Territory"

    # GB: neither region nor state select.
    get people_location_map_path(filter: { country: "GB" })
    assert_select "select[name='filter[region]']", count: 0
    assert_select "select[name='filter[state]']", count: 0
  end

  test "changing country via for_country drops carried-over state and region, and links never carry for_country" do
    place(@outsider, country: "AU", state: "WA", city: "Perth", lat: -31.95, lng: 115.86)
    place(person(:prospective_ranger), country: "AU", state: "NSW", city: "Sydney", lat: -33.87, lng: 151.21)

    # Submitting AU with WA still selected from US drops WA and shows all of Australia.
    get people_location_map_path(filter: { country: "AU", state: "WA", for_country: "US" })

    assert_response :success
    assert_select "a[aria-label='Remove filter: Country: Australia']", count: 1
    assert_select "a[aria-label^='Remove filter: State']", count: 0
    assert_select "table tbody th", text: "Perth, WA"
    assert_select "table tbody th", text: "Sydney, NSW"
    assert_select "form input[type='hidden'][name='filter[for_country]'][value='AU']", count: 1

    # No chip href and no CSV href carries for_country.
    assert_select "a[aria-label^='Remove filter:'][href*='for_country']", count: 0
    assert_select "a[href*='.csv']", count: 1
    assert_select "a[href*='.csv'][href*='for_country']", count: 0

    # Submitting US with Pacific still selected from CA drops region and shows all US areas.
    get people_location_map_path(filter: { country: "US", region: "Pacific", for_country: "CA" })

    assert_response :success
    assert_select "a[aria-label='Remove filter: Country: United States']", count: 1
    assert_select "a[aria-label^='Remove filter: Region:']", count: 0
    assert_select "table tbody th", text: "Reno, NV"
    assert_select "table tbody th", text: "Oakland, CA"

    # When for_country matches country, or is blank/non-scalar, state is kept.
    [
      people_location_map_path(filter: { country: "AU", state: "WA", for_country: "AU" }),
      "#{people_location_map_path}?filter[country]=AU&filter[state]=WA&filter[for_country]=",
      "#{people_location_map_path}?filter[country]=AU&filter[state]=WA&filter[for_country][]=US",
      "#{people_location_map_path}?filter[country]=AU&filter[state]=WA&filter[for_country][a]=US"
    ].each do |url|
      get url

      assert_response :success
      assert_select "a[aria-label='Remove filter: State/Territory: Western Australia']", count: 1
      assert_select "table tbody tr", count: 1
      assert_select "table tbody th", text: "Perth, WA"
      assert_select "a[aria-label^='Remove filter:'][href*='for_country']", count: 0
      assert_select "a[href*='.csv'][href*='for_country']", count: 0
    end

    # When no country is in force (or country is unknown), the form omits filter[for_country].
    [
      people_location_map_path,
      people_location_map_path(filter: { country: "", state: "WA", for_country: "US" }),
      people_location_map_path(filter: { country: "ZZ", state: "WA", for_country: "US" })
    ].each do |url|
      get url

      assert_response :success
      assert_select "input[name='filter[for_country]']", count: 0
      assert_only_default_chip
    end
  end

  test "CSV request with changed for_country exports all rows for the new country" do
    place(@outsider, country: "AU", state: "WA", city: "Perth", lat: -31.95, lng: 115.86)
    place(person(:prospective_ranger), country: "AU", state: "NSW", city: "Sydney", lat: -33.87, lng: 151.21)

    get people_location_map_path(filter: { country: "AU", state: "WA", for_country: "US" }, format: :csv)

    assert_response :success
    lines = response.body.lines.map(&:chomp)
    assert_equal "Area,People", lines.first
    assert_equal ['"Perth, WA",1', '"Sydney, NSW",1'], lines[1..]
  end

  # ---------------------------------------------------------------- map

  test "configured map renders the Stimulus wrapper with key, map ID, and one-decimal areas only" do
    set_setting(Setting::GOOGLE_MAPS_BROWSER_KEY, "browser-maps-key-123")
    set_setting(Setting::GOOGLE_MAPS_MAP_ID, "map-id-456")
    set_setting(Setting::GOOGLE_GEOCODING_API, "secret-geocoding-key-999")

    get people_location_map_path

    assert_response :success
    assert_not_includes response.body, "The map is not turned on."
    assert_not_includes response.body, "secret-geocoding-key-999"

    wrapper = assert_select("[data-controller='location-map'][data-morph-skip]").sole
    assert_equal "browser-maps-key-123", wrapper["data-location-map-key-value"]
    assert_equal "map-id-456", wrapper["data-location-map-map-id-value"]
    assert_equal people_location_map_area_path, wrapper["data-location-map-area-url-value"]
    # Who is in an area is asked for one bubble at a time.
    assert_not_includes response.body, @second.callsign

    areas = JSON.parse(wrapper["data-location-map-areas-value"])
    assert_equal [
      { "label" => "Oakland, CA, United States", "count" => 2, "lat" => 37.8, "lng" => -122.4 },
      { "label" => "Reno, NV, United States", "count" => 1, "lat" => 39.5, "lng" => -119.8 },
      { "label" => "Vancouver, BC, Canada", "count" => 1, "lat" => 49.3, "lng" => -123.1 }
    ], areas

    assert_select "[data-location-map-target='canvas'][role='region'][aria-label='Map of areas']", count: 1
    assert_select "[data-location-map-target='error'].hidden",
                  text: /The map could not be loaded\. The table lists the same areas\./
    assert_includes card_answer("How exact is the map?"), "busiest spot"
  end

  test "blank or missing map settings show the info notice and no map element" do
    # The map needs all three settings, so each case leaves exactly one out.
    [
      [nil, nil, "geocoding-key"],
      ["", "", "geocoding-key"],
      ["browser-key-only", "", "geocoding-key"],
      ["", "map-id-only", "geocoding-key"],
      ["   ", "map-id-only", "geocoding-key"],
      ["browser-key-only", "   ", "geocoding-key"],
      ["browser-key", "map-id", nil],
      ["browser-key", "map-id", "   "]
    ].each do |key, map_id, geocoding_key|
      Setting.where(name: [
        Setting::GOOGLE_MAPS_BROWSER_KEY,
        Setting::GOOGLE_MAPS_MAP_ID,
        Setting::GOOGLE_GEOCODING_API
      ]).delete_all
      set_setting(Setting::GOOGLE_MAPS_BROWSER_KEY, key) unless key.nil?
      set_setting(Setting::GOOGLE_MAPS_MAP_ID, map_id) unless map_id.nil?
      set_setting(Setting::GOOGLE_GEOCODING_API, geocoding_key) unless geocoding_key.nil?
      Rails.cache.clear

      get people_location_map_path

      assert_response :success
      assert_includes response.body, "The map is not turned on."
      assert_select "[data-controller='location-map']", count: 0
    end
  end

  # Owner's ruling 2026-12-21: one Google key may serve the map and geocoding.
  test "a browser key equal to the geocoding key turns the map on" do
    set_setting(Setting::GOOGLE_GEOCODING_API, "one-shared-key")
    set_setting(Setting::GOOGLE_MAPS_BROWSER_KEY, "one-shared-key")
    set_setting(Setting::GOOGLE_MAPS_MAP_ID, "map-id-456")

    get people_location_map_path

    assert_response :success
    wrapper = assert_select("[data-controller='location-map']").sole
    assert_equal "one-shared-key", wrapper["data-location-map-key-value"]
    assert_not_includes response.body, "The map is not turned on."
  end

  test "area labels with markup characters are escaped in the response body and preserved as text in data" do
    set_setting(Setting::GOOGLE_MAPS_BROWSER_KEY, "browser-maps-key-123")
    set_setting(Setting::GOOGLE_MAPS_MAP_ID, "map-id-456")
    set_setting(Setting::GOOGLE_GEOCODING_API, "secret-geocoding-key-999")
    place(@admin, country: "US", state: "NV", city: '<b>Elko</b> & "East"', lat: 40.83, lng: -115.76)

    get people_location_map_path(filter: { country: "US", state: "NV" })

    assert_response :success
    assert_not_includes response.body, "<b>Elko</b>"
    assert_select "table tbody th b", count: 0
    assert_select "table tbody th", text: '<b>Elko</b> & "East", NV'

    wrapper = assert_select("[data-controller='location-map']").sole
    areas = JSON.parse(wrapper["data-location-map-areas-value"])
    assert_equal ['<b>Elko</b> & "East", NV'], areas.map { |area| area["label"] }
  end

  # ---------------------------------------------------------------- one area's people

  test "an area lists the callsign and status of its people alone, by callsign, under the page's filters" do
    @third.update_column(:status, Person::INACTIVE)
    both = { filter: { country: "US", statuses: [Person::ACTIVE, Person::INACTIVE] } }

    get people_location_map_area_path(lat: 37.8, lng: -122.4, **both)

    assert_response :success
    assert_select "turbo-frame#modal dialog.modal-end h3", text: "Oakland, CA"
    assert_select "dialog p", text: "2 people"
    rows = css_select("dialog tbody tr").map { |row| row.css("th, td").map { |cell| cell.text.strip } }
    assert_equal [[@second.callsign, "active"], [@third.callsign, "inactive"]].sort_by { |callsign, _| callsign.downcase }, rows
    assert_select "dialog tbody a[href='#{person_path(@second)}'][data-turbo-frame='_top']", text: @second.callsign

    # Active alone, the default: one of the two is left, in San Francisco.
    get people_location_map_area_path(lat: 37.8, lng: -122.4)

    assert_select "dialog h3", text: "San Francisco, CA, United States"
    assert_select "dialog p", text: "1 person"
    assert_select "dialog tbody tr", count: 1
  end

  # JavaScript writes 38.0 as "38".
  test "an area on a whole degree is found" do
    place(@admin, country: "US", state: "NV", city: "Tonopah", lat: 38.0, lng: -117.0)

    get "#{people_location_map_area_path}?lat=38&lng=-117"

    assert_response :success
    assert_select "dialog tbody tr", count: 1
  end

  test "a position with no area says so instead of opening the slide-out" do
    ["?lat=10&lng=10", "?lat[]=37.8&lng[a]=1", ""].each do |query|
      get "#{people_location_map_area_path}#{query}"

      assert_response :success
      assert_equal "text/vnd.turbo-stream.html", response.media_type
      assert_includes response.body, "That area has changed. Reload the page to redraw the map."
      assert_select "dialog", count: 0
    end
  end

  test "an area opens for the roles that can open People by Location" do
    [@admin, @mentor, @trainer, @vc].each do |reader|
      sign_in_as(reader)
      get people_location_map_area_path(lat: 37.8, lng: -122.4)

      assert_response :success
      assert_select "dialog tbody th", text: @second.callsign
    end

    sign_in_as(@outsider)
    get people_location_map_area_path(lat: 37.8, lng: -122.4)
    assert_redirected_to me_root_path
  end

  # They see how many live in a place, and never who.
  test "an ART trainer gets the map without its areas' people" do
    set_setting(Setting::GOOGLE_MAPS_BROWSER_KEY, "browser-maps-key-123")
    set_setting(Setting::GOOGLE_MAPS_MAP_ID, "map-id-456")
    set_setting(Setting::GOOGLE_GEOCODING_API, "secret-geocoding-key-999")
    get people_location_map_path
    assert_includes card_answer("Who is in an area?"), "callsign and status"

    role_id = Role::ART_TRAINER_BASE | Position::GREEN_DOT_TRAINING
    ensure_role(role_id, "ART Green Dot Interface")
    grant_role(@outsider, role_id)
    sign_in_as(@outsider)

    get people_location_map_path
    assert_select "[data-controller='location-map']", count: 1
    assert_select "[data-location-map-area-url-value]", count: 0
    assert_select "dt", text: "Who is in an area?", count: 0

    get people_location_map_area_path(lat: 37.8, lng: -122.4)
    assert_redirected_to me_root_path
    assert_not_includes response.body, @second.callsign
  end

  # ---------------------------------------------------------------- empty states

  test "empty state when nobody matches the filters has no table, no map, no notice, and no export link" do
    set_setting(Setting::GOOGLE_MAPS_BROWSER_KEY, "browser-maps-key-123")
    set_setting(Setting::GOOGLE_MAPS_MAP_ID, "map-id-456")
    set_setting(Setting::GOOGLE_GEOCODING_API, "secret-geocoding-key-999")

    get people_location_map_path(filter: { country: "US", state: "ME" })

    assert_response :success
    assert_includes response.body, "No one matches these filters."
    assert_select "table", count: 0
    assert_select "[data-controller='location-map']", count: 0
    assert_not_includes response.body, "The map is not turned on."
    assert_select "a[href*='.csv']", count: 0
  end

  test "empty state when people match but none have a map position has no table, no map, no notice, and no export link" do
    place(@outsider, country: "GB", state: "", city: "London", lat: nil, lng: nil)

    get people_location_map_path(filter: { country: "GB" })

    assert_response :success
    assert_includes response.body, "No one here has a map position yet."
    assert_select "table", count: 0
    assert_select "[data-controller='location-map']", count: 0
    assert_not_includes response.body, "The map is not turned on."
    assert_select "a[href*='.csv']", count: 0
  end

  # ---------------------------------------------------------------- CSV

  test "CSV exports header and filtered rows in page order with no coordinates and no map settings" do
    set_setting(Setting::GOOGLE_MAPS_BROWSER_KEY, "browser-maps-key-123")
    set_setting(Setting::GOOGLE_MAPS_MAP_ID, "map-id-456")
    set_setting(Setting::GOOGLE_GEOCODING_API, "secret-geocoding-key-999")

    get people_location_map_path(filter: { country: "US" }, format: :csv)

    assert_response :success
    assert_equal "text/csv; charset=utf-8", response.content_type
    assert_includes response.headers["Content-Disposition"], "people-location-map.csv"

    lines = response.body.lines.map(&:chomp)
    assert_equal "Area,People", lines.first
    assert_equal ['"Oakland, CA",2', '"Reno, NV",1'], lines[1..]
    assert_not_includes response.body, "37.8"
    assert_not_includes response.body, "-122.4"
    assert_not_includes response.body, "39.5"
    assert_not_includes response.body, "-119.8"
    assert_not_includes response.body, "browser-maps-key-123"
    assert_not_includes response.body, "map-id-456"
    assert_not_includes response.body, "secret-geocoding-key-999"
  end
end
