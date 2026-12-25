# frozen_string_literal: true

# Records one manual vehicle authorization for each callsign on the list
# through VehicleEligibility.authorize so person_authorization, action_logs,
# and the menu cache stay in step.
class BulkUpload::AuthorizationHandler < BulkUpload::Handler
  # Action id to PersonAuthorization type. Action ids keep their existing
  # bulk-history spellings while person_authorization keys on the type.
  TYPES = {
    "org_vehicle_insurance" => PersonAuthorization::ORG_VEHICLE_INSURANCE,
    "mvr_eligible" => PersonAuthorization::MVR_ELIGIBLE,
    "may_request_stickers" => PersonAuthorization::PERSONAL_VEHICLE
  }.freeze

  def initialize(...)
    super
    @type = TYPES[action.id]
    return if @type

    raise ArgumentError, "#{self.class} cannot record authorization [#{action.id}]"
  end

  # One query for the year's manual rows. A person already eligible through a
  # team, position, or sign-up can still be given a manual authorization.
  def preload(entries)
    person_ids = ids(entries)
    @authorized_ids = if person_ids.empty?
                        Set.new
                      else
                        PersonAuthorization.where(
                          person_id: person_ids,
                          year:,
                          authorization_type: @type,
                          authorized_thru: PersonAuthorization::MANUAL
                        ).pluck(:person_id).to_set
                      end
  end

  def decide(entry)
    return entry.decide(:invalid, "This action takes a callsign only") unless bare?(entry)
    return entry.decide(:no_change, "Already recorded for #{year}") if authorized?(entry)

    entry.decide(:change)
  end

  def apply(entry)
    VehicleEligibility.authorize(
      person_id: entry.person.id,
      year:,
      type: @type,
      authorized_by_id: Current.person&.id,
      reason:
    )
  end

  private

  def authorized?(entry) = @authorized_ids.include?(entry.person.id)
end
