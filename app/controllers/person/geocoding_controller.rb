# frozen_string_literal: true

class Person::GeocodingController < ApplicationController
  layout "person"

  include PersonConcern

  authorize_role [Role::ADMIN]

  def show
  end

  def update
    if @person.update_fields(params.expect(person: [:geocoding_status, :latitude, :longitude]))
      redirect_to person_geocoding_path(@person), success: "Geocoding updated."
    else
      flash.now[:error] = "Geocoding could not be saved due to form errors."
      render :show, status: :unprocessable_entity
    end
  end

  def geocode
    case PersonGeocoder.call(@person)
    when :success
      redirect_to person_geocoding_path(@person), success: "Address geocoded."
    when :failed
      redirect_to person_geocoding_path(@person), error: "Google could not find coordinates for this address."
    when :none
      redirect_to person_geocoding_path(@person), info: "There is no mailing address to geocode."
    when :stale
      redirect_to person_geocoding_path(@person), info: "The mailing address changed while geocoding. Try again."
    end
  rescue PersonGeocoder::NotConfigured
    redirect_to person_geocoding_path(@person),
                error: "Geocoding is not configured. Set the #{Setting::GOOGLE_GEOCODING_API} setting first."
  rescue PersonGeocoder::ServiceError => e
    # The message names the failure and never holds the API key.
    redirect_to person_geocoding_path(@person), error: "#{e.message.delete_suffix(".")}."
  end
end
