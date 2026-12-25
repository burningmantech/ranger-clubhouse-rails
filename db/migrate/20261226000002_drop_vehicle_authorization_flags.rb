# frozen_string_literal: true

# Loaded already when both run in one go.
require_relative "20261226000001_create_person_authorization" unless defined?(CreatePersonAuthorization)

# The second half of CreatePersonAuthorization: the three flags
# person_authorization replaced go, and the (year, mvr_eligible) index becomes
# an index on year.
#
# Not to be deployed together with CreatePersonAuthorization: the release
# before that one reads the flags this drops, while the release with it
# ignores them.
class DropVehicleAuthorizationFlags < CreatePersonAuthorization
  MISMATCH_SAMPLE_LIMIT = 20

  # One ALTER TABLE keeps the drop and index swap atomic on MariaDB; otherwise
  # MariaDB shrinks the old index to (year) under its old name and a failed run
  # cannot be repeated.
  def up
    return unless column_exists?(:person_event, :mvr_eligible)

    convert_late_flags

    change_table :person_event, bulk: true do |t|
      t.remove(*MANUAL_FLAGS.values)
      t.remove_index name: "person_event_year_mvr_eligible_index"
      t.index :year
    end
  end

  # The flags come back off. The release before this one ignores them, and
  # CreatePersonAuthorization#down fills them in for the one before that.
  def down
    return if column_exists?(:person_event, :mvr_eligible)

    change_table :person_event, bulk: true do |t|
      t.boolean :may_request_stickers, null: false, default: false, after: :year
      t.boolean :org_vehicle_insurance, null: false, default: false, after: :may_request_stickers
      t.boolean :mvr_eligible, null: false, default: false, after: :lms_enrolled_at
      t.remove_index :year
      t.index [:year, :mvr_eligible], name: "person_event_year_mvr_eligible_index"
    end
  end

  private

  # Picks up flags set by the release before CreatePersonAuthorization while
  # that one was taking over, skips any revoked on the new page since, and
  # reports manual rows whose flag was turned off on the old release.
  def convert_late_flags
    people = existing_person_ids
    timelines = build_flag_timelines
    revoked = manual_authorization_log_keys("person-authorization-delete")
    created = manual_authorization_log_keys("person-authorization-create")

    MANUAL_FLAGS.each_key do |type|
      flagged = flagged_keys_for(type, people)
      recorded = MigrationPersonAuthorization.where(authorization_type: type, authorized_thru: MANUAL)
                                             .pluck(:person_id, :year)
                                             .to_set

      rows = []
      revoked_count = 0

      (flagged - recorded).each do |person_id, year|
        if revoked.include?([person_id, type, year])
          revoked_count += 1
          next
        end

        entry = timelines[[person_id, type, year]]
        rows << {
          person_id:,
          year:,
          authorization_type: type,
          authorized_thru: MANUAL,
          entity_id: NO_ENTITY,
          authorized_at: entry&.dig(:authorized_at),
          authorized_by_id: entry&.dig(:authorized_by_id)
        }
      end

      insert_authorizations(rows)

      turned_off = (recorded - flagged).reject { |person_id, year| created.include?([person_id, type, year]) }.sort
      sample = turned_off.first(MISMATCH_SAMPLE_LIMIT).map { |person_id, year| "#{person_id}/#{year}" }.join(", ")
      suffix = sample.empty? ? "" : " (#{sample})"

      say "#{type}: #{rows.size} late rows added, #{revoked_count} revoked since, " \
          "#{turned_off.size} manual rows with flag turned off since#{suffix}", true
    end
  end

  # ApplicationRecord#record_audit writes flat attributes for both create and
  # delete of PersonAuthorization.
  def manual_authorization_log_keys(event)
    keys = Set.new
    each_event_log(event) do |log, data|
      next unless data["authorized_thru"] == MANUAL

      person_id = parse_id(data["person_id"]) || log.target_person_id
      year = parse_id(data["year"])
      type = data["authorization_type"]
      next unless person_id&.positive? && year&.positive? && MANUAL_FLAGS.key?(type)

      keys << [person_id, type, year]
    end
    keys
  end
end
