# frozen_string_literal: true

# Reconciles team, position, and sign-up vehicle authorizations for the current
# year: renews them each January 1 and catches anything that bypassed the live
# sync hooks. Touches nothing outside the database, so every deployment runs it.
class SyncVehicleAuthorizationsJob < ApplicationJob
  def perform
    VehicleEligibility.sync(year: Current.year)
  end
end
