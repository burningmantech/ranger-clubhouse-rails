# frozen_string_literal: true

class VehicleDashboard
  attr_reader :person, :year

  def initialize(person, year)
    @person = person
    @year = year
  end

  def mvr_eligible?
    authorization_types.include?(PersonAuthorization::MVR_ELIGIBLE)
  end

  def pvr_eligible?
    authorization_types.include?(PersonAuthorization::PERSONAL_VEHICLE)
  end

  def motorpool_agreement_signed?
    return @motorpool_signed if defined?(@motorpool_signed)

    @motorpool_signed = Agreements.did_sign_document?(person, Document::MOTORPOOL_POLICY_TAG, year:)
  end

  def personal_vehicle_agreement_signed?
    return @pv_agreement_signed if defined?(@pv_agreement_signed)

    @pv_agreement_signed = Agreements.did_sign_document?(person, Document::PERSONAL_VEHICLE_AGREEMENT_TAG, year:)
  end

  def mvr_approved?
    authorization_types.include?(PersonAuthorization::ORG_VEHICLE_INSURANCE)
  end

  def mvr_deadline_info
    @mvr_deadline_info ||= VehicleEligibility.retrieve_mvr_deadline
  end

  def mvr_deadline
    mvr_deadline_info[0]
  end

  def mvr_deadline_passed?
    mvr_deadline_info[1]
  end

  def vehicles
    @vehicles ||= Vehicle.find_for_query(person_id: person.id, event_year: year)
  end

  def any_eligible?
    mvr_eligible? || pvr_eligible?
  end

  def days_until_mvr_deadline
    return nil if mvr_deadline.nil?

    (mvr_deadline.to_date - Current.today.to_date).to_i
  end

  private

  def authorization_types
    @authorization_types ||= PersonAuthorization.types_for(person.id, year)
  end
end
