# frozen_string_literal: true

# Loaded already when both run in one go.
require_relative "20261225000001_create_person_agreement" unless defined?(CreatePersonAgreement)

# The second half of CreatePersonAgreement: the six flags person_agreement
# replaced go.
#
# Not to be deployed together with CreatePersonAgreement: the release before
# that one reads the flags this drops, while the release with it ignores them.
class DropAgreementFlags < CreatePersonAgreement
  # DDL is committed at once here, so a run that died part way left some of it
  # behind: the next run picks up where it stopped.
  def up
    if column_exists?(:person_event, :signed_nda)
      convert_late_signatures
      remove_columns :person_event, *ANNUAL_AGREEMENTS.values
    end

    remove_column :person, :behavioral_agreement, if_exists: true
  end

  # The flags come back off. The release before this one ignores them, and
  # CreatePersonAgreement#down fills them in for the one before that.
  def down
    add_column :person, :behavioral_agreement, :boolean, null: false, default: false
    add_columns :person_event, *ANNUAL_AGREEMENTS.values, type: :boolean, null: false, default: false
  end

  private

  # What the release before CreatePersonAgreement took while that one was
  # taking over: a flag and a log row, and nothing in person_agreement. A flag
  # whose log does not end on signed belongs to a signature removed since.
  def convert_late_signatures
    people = existing_person_ids
    timelines = build_timelines
    histories = load_document_histories

    AGREEMENTS.each_key do |tag|
      recorded = MigrationPersonAgreement.where(agreement_tag: tag).pluck(:person_id, :year)
      unrecorded = flagged_keys_for(tag, people).subtract(recorded)

      rows = unrecorded.filter_map do |person_id, year|
        signature = timelines[[person_id, tag, year]]
        next unless signature

        { person_id:, agreement_tag: tag, year:, **signature,
          agreement_version: version_for(histories[tag], signature[:signed_at]) }
      end
      insert_agreements(rows)

      say "#{tag}: #{rows.size} late signatures added, #{unrecorded.size - rows.size} removed since", true
    end
  end
end
