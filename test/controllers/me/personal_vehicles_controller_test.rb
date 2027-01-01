# frozen_string_literal: true

require "test_helper"

class Me::PersonalVehiclesControllerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper

  setup do
    @person = person(:active_ranger)
    PersonAuthorization.where(person_id: @person.id).delete_all
    sign_in_as(@person)
  end

  # The Vehicle Dashboard's gate: a working status and a vehicle authorization
  # for the year. Without one, no request can be filed.
  test "filing a request needs the dashboard's eligibility" do
    assert_no_difference -> { Vehicle.count } do
      post me_vehicles_personal_vehicles_path, params: { vehicle: { vehicle_make: "Subaru" } }
    end
    assert_redirected_to me_root_path

    PersonAuthorization.create!(person: @person, year: Current.year,
                                authorization_type: PersonAuthorization::PERSONAL_VEHICLE,
                                authorized_thru: PersonAuthorization::MANUAL)
    PersonAgreement.create!(person: @person, agreement_tag: Document::PERSONAL_VEHICLE_AGREEMENT_TAG, year: Current.year)
    get new_me_vehicles_personal_vehicle_path
    assert_response :success

    assert_difference -> { Vehicle.count } do
      post me_vehicles_personal_vehicles_path, params: { vehicle: valid_vehicle }
    end
    assert_redirected_to me_vehicles_dashboard_path
  end

  # The dashboard offers a new request only to someone PVR-eligible who has
  # signed the agreement; an MVR authorization alone, or an unsigned agreement,
  # used to let a direct request through.
  test "a new request needs PVR eligibility and the signed agreement" do
    PersonAuthorization.create!(person: @person, year: Current.year,
                                authorization_type: PersonAuthorization::MVR_ELIGIBLE,
                                authorized_thru: PersonAuthorization::MANUAL)
    PersonAgreement.create!(person: @person, agreement_tag: Document::PERSONAL_VEHICLE_AGREEMENT_TAG, year: Current.year)
    assert_refused

    PersonAuthorization.where(person_id: @person.id).delete_all
    PersonAgreement.where(person_id: @person.id).delete_all
    PersonAuthorization.create!(person: @person, year: Current.year,
                                authorization_type: PersonAuthorization::PERSONAL_VEHICLE,
                                authorized_thru: PersonAuthorization::MANUAL)
    assert_refused
  end

  test "a status the dashboard refuses is turned away" do
    sign_in_as(person(:prospective_ranger))

    get new_me_vehicles_personal_vehicle_path
    assert_redirected_to me_root_path
  end

  private

  def valid_vehicle
    { vehicle_make: "Subaru", vehicle_model: "Outback", vehicle_color: "Green", vehicle_year: "2020",
      license_number: "ABC123", license_state: "CA", vehicle_class: "Regular Vehicle" }
  end

  def assert_refused
    get new_me_vehicles_personal_vehicle_path
    assert_redirected_to me_vehicles_dashboard_path
    assert_equal "You are not eligible to submit a Personal Vehicle Request.", flash[:error]

    assert_no_difference -> { Vehicle.count } do
      post me_vehicles_personal_vehicles_path, params: { vehicle: valid_vehicle }
    end
    assert_redirected_to me_vehicles_dashboard_path
  end
end
