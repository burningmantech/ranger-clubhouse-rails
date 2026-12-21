# frozen_string_literal: true

require "test_helper"

class Person::GeocodingControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include AuthenticationTestHelper
  include GeocoderTestHelper
  include PersonTestFactory
  include TimesheetAdminTestHelper

  OK_ANSWER = {
    "status" => "OK",
    "results" => [
      {
        "geometry" => {
          "location" => { "lat" => 37.7749295, "lng" => -122.4194155 },
          "location_type" => "ROOFTOP"
        },
        "partial_match" => false
      }
    ]
  }.freeze

  setup do
    Rails.cache.clear
    Current.reset

    @target = person(:active_ranger)
    @target.update_columns(
      street1: "123 Main St",
      apt: "Apt 4B",
      street2: "Suite 200",
      city: "San Francisco",
      state: "CA",
      zip: "94102",
      country: "US",
      latitude: 37.7749,
      longitude: -122.4194,
      geocoding_status: Person::GEOCODING_SUCCESS
    )
    @target.reload

    [[Role::ADMIN, "Admin"], [Role::VC_INTERFACE, "VC"], [Role::MENTOR_INTERFACE, "Mentor"]].each do |id, title|
      ensure_role(id, title)
    end
  end

  teardown do
    Current.reset
    Rails.cache.clear
  end

  test "admin GET renders the address fields, the form with current values, and the geocode button" do
    viewer("Admin", Role::ADMIN)

    get person_geocoding_path(@target)

    assert_response :success
    assert_select "h1#geocoding-header", text: "Geocoding — #{@target.callsign}"

    assert_select "dt", text: "Street Line 1"
    assert_select "dd", text: "123 Main St"
    assert_select "dt", text: "Apt / Unit"
    assert_select "dd", text: "Apt 4B"
    assert_select "dt", text: "Street Line 2"
    assert_select "dd", text: "Suite 200"
    assert_select "dt", text: "City"
    assert_select "dd", text: "San Francisco"
    assert_select "dt", text: "State"
    assert_select "dd", text: "CA"
    assert_select "dt", text: "Postal Code"
    assert_select "dd", text: "94102"
    assert_select "dt", text: "Country"
    assert_select "dd", text: "United States"

    assert_select "a[href=?][data-turbo-method='post']", geocode_person_geocoding_path(@target),
                  text: /Geocode Address/, count: 1

    assert_select "form[action=?]", person_geocoding_path(@target) do
      assert_select "select[name='person[geocoding_status]'] option[selected][value=?]", Person::GEOCODING_SUCCESS
      assert_select "input[name='person[latitude]'][value=?]", @target.latitude.to_s
      assert_select "input[name='person[longitude]'][value=?]", @target.longitude.to_s
    end
  end

  test "admin GET for a person with no address hides the geocode button" do
    viewer("Admin", Role::ADMIN)
    @target.update_columns(street1: "", apt: "", street2: "", city: "", state: "", zip: "", country: "")

    get person_geocoding_path(@target)

    assert_response :success
    assert_includes response.body, "No mailing address on file."
    assert_select "a[href=?]", geocode_person_geocoding_path(@target), count: 0
    assert_select "form[action=?]", person_geocoding_path(@target), count: 1
  end

  test "VC, Mentor, and a role-less signed-in person are refused on GET, PATCH, and POST geocode" do
    set_api_key("test-geocoding-key")
    untouched = @target.attributes.slice("geocoding_status", "latitude", "longitude", "street1", "city")

    [
      ["VCViewer", Role::VC_INTERFACE],
      ["MentorViewer", Role::MENTOR_INTERFACE],
      ["PlainViewer", nil]
    ].each do |callsign, role_id|
      viewer(callsign, *Array(role_id))

      get person_geocoding_path(@target)
      assert_redirected_to me_root_path

      patch person_geocoding_path(@target), params: {
        person: { geocoding_status: Person::GEOCODING_FAILED, latitude: "10.0", longitude: "20.0" }
      }
      assert_redirected_to me_root_path

      with_fake_geocoder(OK_ANSWER) do |requests|
        post geocode_person_geocoding_path(@target)
        assert_redirected_to me_root_path
        assert_empty requests
      end

      assert_equal untouched, @target.reload.attributes.slice("geocoding_status", "latitude", "longitude", "street1", "city")
    end
  end

  test "signed-out requests are redirected to sign in on GET, PATCH, and POST geocode" do
    set_api_key("test-geocoding-key")
    untouched = @target.attributes.slice("geocoding_status", "latitude", "longitude")

    get person_geocoding_path(@target)
    assert_redirected_to root_path

    patch person_geocoding_path(@target), params: {
      person: { geocoding_status: Person::GEOCODING_FAILED, latitude: "10.0", longitude: "20.0" }
    }
    assert_redirected_to root_path

    with_fake_geocoder(OK_ANSWER) do |requests|
      post geocode_person_geocoding_path(@target)
      assert_redirected_to root_path
      assert_empty requests
    end

    assert_equal untouched, @target.reload.attributes.slice("geocoding_status", "latitude", "longitude")
  end

  test "admin PATCH updates status and coordinates, writes one person-update log, and enqueues no job" do
    admin = viewer("Admin", Role::ADMIN)

    assert_no_enqueued_jobs only: GeocodePersonJob do
      assert_difference -> { ActionLog.where(event: "person-update", target_person_id: @target.id).count }, 1 do
        patch person_geocoding_path(@target), params: {
          person: {
            geocoding_status: Person::GEOCODING_FAILED,
            latitude: "40.7864",
            longitude: "-119.2065"
          }
        }
      end
    end

    assert_redirected_to person_geocoding_path(@target)
    assert_equal "Geocoding updated.", flash[:success]

    @target.reload
    assert_equal Person::GEOCODING_FAILED, @target.geocoding_status
    assert_in_delta 40.7864, @target.latitude.to_f, 1e-4
    assert_in_delta(-119.2065, @target.longitude.to_f, 1e-4)

    log = ActionLog.where(event: "person-update", target_person_id: @target.id).order(:id).last
    assert_equal admin.id, log.person_id
  end

  test "admin PATCH blanking both coordinates stores NULL in the database" do
    viewer("Admin", Role::ADMIN)

    patch person_geocoding_path(@target), params: {
      person: {
        geocoding_status: Person::GEOCODING_NONE,
        latitude: "",
        longitude: ""
      }
    }

    assert_redirected_to person_geocoding_path(@target)
    assert_equal "Geocoding updated.", flash[:success]

    @target.reload
    assert_equal Person::GEOCODING_NONE, @target.geocoding_status
    assert_nil @target.latitude
    assert_nil @target.longitude
  end

  test "admin PATCH rejects invalid status and coordinate values with 422 and field errors" do
    viewer("Admin", Role::ADMIN)
    untouched = @target.attributes.slice("geocoding_status", "latitude", "longitude")

    [
      [{ geocoding_status: "done" }, "person_geocoding_status"],
      [{ latitude: "91" }, "person_latitude"],
      [{ longitude: "-181" }, "person_longitude"],
      [{ latitude: "abc" }, "person_latitude"]
    ].each do |attrs, field_id|
      patch person_geocoding_path(@target), params: { person: attrs }

      assert_response :unprocessable_entity, "expected 422 for #{attrs.inspect}"
      assert_select "##{field_id}[aria-invalid='true']", count: 1
      assert_select "[role='alert']", minimum: 1
      assert_equal untouched, @target.reload.attributes.slice("geocoding_status", "latitude", "longitude")
    end
  end

  test "admin PATCH rejects a lone coordinate or pending with coordinates with 422 and leaves DB unchanged" do
    viewer("Admin", Role::ADMIN)
    untouched = @target.attributes.slice("geocoding_status", "latitude", "longitude")

    [
      [{ geocoding_status: Person::GEOCODING_SUCCESS, latitude: "40.5", longitude: "" }, "person_longitude"],
      [{ geocoding_status: Person::GEOCODING_SUCCESS, latitude: "", longitude: "-119.2" }, "person_latitude"],
      [{ geocoding_status: Person::GEOCODING_PENDING, latitude: "40.5", longitude: "-119.2" }, "person_geocoding_status"]
    ].each do |attrs, field_id|
      patch person_geocoding_path(@target), params: { person: attrs }

      assert_response :unprocessable_entity, "expected 422 for #{attrs.inspect}"
      assert_select "##{field_id}[aria-invalid='true']", count: 1
      assert_select "[role='alert']", minimum: 1
      assert_equal untouched, @target.reload.attributes.slice("geocoding_status", "latitude", "longitude")
    end
  end

  test "admin PATCH saves coordinates with success, failed, or none status" do
    viewer("Admin", Role::ADMIN)

    [Person::GEOCODING_SUCCESS, Person::GEOCODING_FAILED, Person::GEOCODING_NONE].each do |status|
      patch person_geocoding_path(@target), params: {
        person: { geocoding_status: status, latitude: "40.5", longitude: "-119.2" }
      }

      assert_redirected_to person_geocoding_path(@target)
      @target.reload
      assert_equal status, @target.geocoding_status
      assert_in_delta 40.5, @target.latitude.to_f, 1e-4
      assert_in_delta(-119.2, @target.longitude.to_f, 1e-4)
    end
  end

  test "admin PATCH saves blank coordinates with every status" do
    viewer("Admin", Role::ADMIN)

    Person::GEOCODING_STATUSES.each do |status|
      patch person_geocoding_path(@target), params: {
        person: { geocoding_status: status, latitude: "", longitude: "" }
      }

      assert_redirected_to person_geocoding_path(@target)
      @target.reload
      assert_equal status, @target.geocoding_status
      assert_nil @target.latitude
      assert_nil @target.longitude
    end
  end

  test "admin PATCH ignores extra person fields" do
    viewer("Admin", Role::ADMIN)
    original_callsign = @target.callsign
    original_street1 = @target.street1
    original_status = @target.status

    assert_no_enqueued_jobs only: GeocodePersonJob do
      patch person_geocoding_path(@target), params: {
        person: {
          geocoding_status: Person::GEOCODING_PENDING,
          latitude: "",
          longitude: "",
          callsign: "HackedCallsign",
          street1: "999 Hacker Way",
          status: Person::RETIRED
        }
      }
    end

    assert_redirected_to person_geocoding_path(@target)
    @target.reload
    assert_equal Person::GEOCODING_PENDING, @target.geocoding_status
    assert_nil @target.latitude
    assert_nil @target.longitude
    assert_equal original_callsign, @target.callsign
    assert_equal original_street1, @target.street1
    assert_equal original_status, @target.status
  end

  test "admin PATCH without person key responds 400" do
    viewer("Admin", Role::ADMIN)

    patch person_geocoding_path(@target), params: { latitude: "37.7" }

    assert_response :bad_request
  end

  test "admin POST geocode with OK answer stores coordinates, marks success, and redirects with success flash" do
    viewer("Admin", Role::ADMIN)
    set_api_key("test-geocoding-key")
    @target.update_columns(latitude: nil, longitude: nil, geocoding_status: Person::GEOCODING_PENDING)

    with_fake_geocoder(OK_ANSWER) do |requests|
      post geocode_person_geocoding_path(@target)
      assert_equal 1, requests.size
    end

    assert_redirected_to person_geocoding_path(@target)
    assert_equal "Address geocoded.", flash[:success]

    @target.reload
    assert_equal Person::GEOCODING_SUCCESS, @target.geocoding_status
    assert_in_delta 37.7749295, @target.latitude.to_f, 1e-6
    assert_in_delta(-122.4194155, @target.longitude.to_f, 1e-6)
  end

  test "admin POST geocode with ZERO_RESULTS marks failed and shows an error flash" do
    viewer("Admin", Role::ADMIN)
    set_api_key("test-geocoding-key")

    with_fake_geocoder({ "status" => "ZERO_RESULTS", "results" => [] }) do |requests|
      post geocode_person_geocoding_path(@target)
      assert_equal 1, requests.size
    end

    assert_redirected_to person_geocoding_path(@target)
    assert_match(/Google could not find/i, flash[:error])

    @target.reload
    assert_equal Person::GEOCODING_FAILED, @target.geocoding_status
    assert_nil @target.latitude
    assert_nil @target.longitude
  end

  test "admin POST geocode with REQUEST_DENIED leaves person unchanged and shows an error flash without 500" do
    viewer("Admin", Role::ADMIN)
    set_api_key("test-geocoding-key")
    untouched = @target.attributes.slice("geocoding_status", "latitude", "longitude")

    with_fake_geocoder({ "status" => "REQUEST_DENIED", "error_message" => "The provided API key is invalid." }) do |requests|
      post geocode_person_geocoding_path(@target)
      assert_equal 1, requests.size
    end

    assert_redirected_to person_geocoding_path(@target)
    assert flash[:error].present?
    assert_not_includes flash[:error], "ServiceError"
    assert_equal untouched, @target.reload.attributes.slice("geocoding_status", "latitude", "longitude")
  end

  test "admin POST geocode with blank setting makes zero requests and names GoogleGeocodingAPI" do
    viewer("Admin", Role::ADMIN)
    set_api_key("")
    untouched = @target.attributes.slice("geocoding_status", "latitude", "longitude")

    with_fake_geocoder(OK_ANSWER) do |requests|
      post geocode_person_geocoding_path(@target)
      assert_empty requests
    end

    assert_redirected_to person_geocoding_path(@target)
    assert_includes flash[:error], Setting::GOOGLE_GEOCODING_API
    assert_equal untouched, @target.reload.attributes.slice("geocoding_status", "latitude", "longitude")
  end

  test "admin POST geocode with no address makes zero requests and shows a notice" do
    viewer("Admin", Role::ADMIN)
    set_api_key("test-geocoding-key")
    @target.update_columns(street1: "", apt: "", street2: "", city: "", state: "", zip: "", country: "")

    with_fake_geocoder(OK_ANSWER) do |requests|
      post geocode_person_geocoding_path(@target)
      assert_empty requests
    end

    assert_redirected_to person_geocoding_path(@target)
    assert_match(/no mailing address/i, flash[:info])
    assert_equal Person::GEOCODING_NONE, @target.reload.geocoding_status
  end

  test "admin POST geocode when the address changes mid-request shows a stale notice" do
    viewer("Admin", Role::ADMIN)
    set_api_key("test-geocoding-key")
    @target.update_columns(latitude: nil, longitude: nil, geocoding_status: Person::GEOCODING_PENDING)

    racy_geocoder = lambda do |_uri|
      Person.where(id: @target.id).update_all(city: "Oakland")
      OK_ANSWER
    end

    with_fake_geocoder(racy_geocoder) do |requests|
      post geocode_person_geocoding_path(@target)
      assert_equal 1, requests.size
    end

    assert_redirected_to person_geocoding_path(@target)
    assert_match(/changed.*try again/i, flash[:info])
    assert_equal Person::GEOCODING_PENDING, @target.reload.geocoding_status
    assert_nil @target.latitude
  end

  private

  def viewer(callsign, *roles)
    person = create_person(callsign)
    roles.each { grant_role(person, it) }
    sign_in_as(person)
    person
  end

  def set_api_key(value)
    Setting.find_or_initialize_by(name: Setting::GOOGLE_GEOCODING_API).update!(value:)
  end
end
