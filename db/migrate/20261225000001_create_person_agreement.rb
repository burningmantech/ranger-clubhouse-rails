# frozen_string_literal: true

# Moves agreement signatures out of boolean flags on person and person_event
# into person_agreement, keeping who signed, when, and which document version
# from action_logs.
#
# The six old columns stay until Release 2 (DropAgreementFlags) so the previous
# release can keep serving while this rolls out.
class CreatePersonAgreement < ActiveRecord::Migration[8.1]
  LIFETIME_YEAR = 0
  BEHAVIORAL_TAG = "behavioral-standards"
  BATCH_SIZE = 1_000

  ANNUAL_AGREEMENTS = {
    "motorpool-policy" => "signed_motorpool_agreement",
    "personal-vehicle-agreement" => "signed_personal_vehicle_agreement",
    "radio-checkout-agreement" => "asset_authorized",
    "sandman-affidavit" => "sandman_affidavit",
    "dept-nda" => "signed_nda"
  }.freeze

  AGREEMENTS = {
    BEHAVIORAL_TAG => "behavioral_agreement",
    **ANNUAL_AGREEMENTS
  }.freeze

  TAG_ALIASES = {
    "behavioral-standards-agreement" => BEHAVIORAL_TAG
  }.freeze

  DOCUMENT_EVENTS = %w[document-create document-update].freeze

  class MigrationPerson < ActiveRecord::Base
    self.table_name = "person"
    self.inheritance_column = nil
  end

  class MigrationPersonEvent < ActiveRecord::Base
    self.table_name = "person_event"
    self.primary_key = [:person_id, :year]
  end

  class MigrationPersonAgreement < ActiveRecord::Base
    self.table_name = "person_agreement"
  end

  class MigrationActionLog < ActiveRecord::Base
    self.table_name = "action_logs"
  end

  class MigrationDocument < ActiveRecord::Base
    self.table_name = "document"
  end

  # DDL commits at once on MariaDB, so a run that stopped part way leaves the
  # table behind; guard creation and let the unique index make repeats harmless.
  def up
    unless table_exists?(:person_agreement)
      create_table :person_agreement do |t|
        t.bigint :person_id, null: false
        t.string :agreement_tag, null: false
        t.integer :year, null: false
        t.datetime :signed_at
        t.bigint :signed_by_id
        t.datetime :agreement_version
        t.index [:person_id, :agreement_tag, :year], unique: true
        t.index [:agreement_tag, :year]
      end
    end
    add_foreign_key :person_agreement, :person unless foreign_key_exists?(:person_agreement, :person)
    MigrationPersonAgreement.reset_column_information

    convert_agreements
  end

  def down
    return unless table_exists?(:person_agreement)

    MigrationPersonAgreement.transaction { restore_flags }
    drop_table :person_agreement
  end

  private

  def convert_agreements
    people = existing_person_ids
    timelines = build_timelines
    histories = load_document_histories

    timelines_by_tag = Hash.new { |h, k| h[k] = {} }
    timelines.each do |(person_id, tag, year), signature|
      next unless people.include?(person_id)

      timelines_by_tag[tag][[person_id, year]] = signature
    end

    AGREEMENTS.each_key do |tag|
      flagged = flagged_keys_for(tag, people)
      logged = timelines_by_tag[tag]
      history = histories[tag]
      without_log = 0

      rows = flagged.map do |person_id, year|
        signature = logged[[person_id, year]]
        if signature
          {
            person_id:,
            agreement_tag: tag,
            year:,
            signed_at: signature[:signed_at],
            signed_by_id: signature[:signed_by_id],
            agreement_version: version_for(history, signature[:signed_at])
          }
        else
          without_log += 1
          {
            person_id:,
            agreement_tag: tag,
            year:,
            signed_at: nil,
            signed_by_id: nil,
            agreement_version: nil
          }
        end
      end

      logged_without_flag = logged.count { |key, _| !flagged.include?(key) }

      before = MigrationPersonAgreement.where(agreement_tag: tag).count
      insert_agreements(rows)
      written = MigrationPersonAgreement.where(agreement_tag: tag).count - before

      say "#{tag}: #{written} rows written, #{without_log} without log, #{logged_without_flag} logged with flag off", true
    end
  end

  # Builds the open signature timeline per [person_id, tag, year] across all
  # signature-bearing events in action_logs.id order. Returns only entries
  # whose timeline ends on signed.
  #
  # Each event type is queried by exact event = ? so InnoDB walks the
  # (event, id) index directly instead of scanning millions of unrelated rows.
  def build_timelines
    transitions = []

    collect_event_transitions("person-create", ["behavioral_agreement"], transitions) do |log, data|
      extract_person_transition(log, data, update: false)
    end
    collect_event_transitions("person-update", ["behavioral_agreement"], transitions) do |log, data|
      extract_person_transition(log, data, update: true)
    end
    collect_event_transitions("person-event-create", ANNUAL_AGREEMENTS.values, transitions) do |log, data|
      extract_person_event_transitions(log, data, update: false)
    end
    collect_event_transitions("person-event-update", ANNUAL_AGREEMENTS.values, transitions) do |log, data|
      extract_person_event_transitions(log, data, update: true)
    end
    collect_event_transitions("agreement-signature", nil, transitions) do |log, data|
      extract_agreement_signature_transition(log, data)
    end

    transitions.sort_by!(&:first)

    timelines = {}
    transitions.each do |_id, person_id, tag, year, signed, actor_id, signed_at|
      key = [person_id, tag, year]
      if signed
        # Clubhouse 2 wrote two rows for one signing; the first wins.
        timelines[key] ||= { signed_at:, signed_by_id: actor_id }
      else
        timelines.delete(key)
      end
    end
    timelines
  end

  def collect_event_transitions(event, keys, transitions)
    scope = MigrationActionLog.where(event:)
    scope = scope.where(data_mentions(keys)) if keys
    scope.select(:id, :person_id, :target_person_id, :created_at, :data)
         .find_each(batch_size: BATCH_SIZE) do |log|
      data = parse_json_object(log.data)
      next unless data

      extracted = yield(log, data)
      transitions.concat(extracted) if extracted
    end
  end

  def extract_person_transition(log, data, update:)
    return unless data.key?("behavioral_agreement")

    subject_id = log.target_person_id || parse_id(data["id"])
    signed = update ? parse_update_flag(data["behavioral_agreement"]) : parse_flag(data["behavioral_agreement"])
    return unless subject_id&.positive? && !signed.nil?

    [[log.id, subject_id, BEHAVIORAL_TAG, LIFETIME_YEAR, signed, log.person_id, log.created_at]]
  end

  def extract_person_event_transitions(log, data, update:)
    composite = data["person_id:year"]
    if composite.is_a?(Hash)
      subject_id = parse_id(composite["person_id"])
      year = parse_id(composite["year"])
    end
    subject_id ||= parse_id(data["person_id"]) || log.target_person_id
    year ||= parse_id(data["year"])
    return unless subject_id&.positive? && year&.positive?

    results = []
    ANNUAL_AGREEMENTS.each do |tag, column|
      next unless data.key?(column)

      signed = update ? parse_update_flag(data[column]) : parse_flag(data[column])
      results << [log.id, subject_id, tag, year, signed, log.person_id, log.created_at] unless signed.nil?
    end
    results
  end

  def extract_agreement_signature_transition(log, data)
    raw_tag = data["tag"]
    return unless raw_tag.is_a?(String)

    tag = TAG_ALIASES.fetch(raw_tag, raw_tag)
    return unless AGREEMENTS.key?(tag)

    subject_id = log.target_person_id || log.person_id
    signed = parse_flag(data["signature"])
    year = (tag == BEHAVIORAL_TAG) ? LIFETIME_YEAR : log.created_at&.year
    return unless subject_id&.positive? && !signed.nil? && year

    [[log.id, subject_id, tag, year, signed, log.person_id, log.created_at]]
  end

  def load_document_histories
    documents = MigrationDocument.where(association_type: "agreement", association_key: AGREEMENTS.keys)
                                 .select(:id, :association_key, :updated_at)
    return {} if documents.empty?

    tag_by_id = {}
    histories = {}
    documents.each do |document|
      tag_by_id[document.id] = document.association_key
      histories[document.association_key] = { updated_at: document.updated_at, edits: [] }
    end

    DOCUMENT_EVENTS.each do |event|
      MigrationActionLog.where(event:)
                        .select(:id, :created_at, :data)
                        .find_each(batch_size: BATCH_SIZE) do |log|
        data = parse_json_object(log.data)
        next unless data

        tag = tag_by_id[parse_id(data["id"])]
        next unless tag && log.created_at

        histories[tag][:edits] << log.created_at
      end
    end

    histories.each_value { |history| history[:edits].sort! }
    histories
  end

  def version_for(history, signed_at)
    return nil unless history && signed_at
    return history[:updated_at] if history[:updated_at] && signed_at >= history[:updated_at]

    history[:edits].reverse_each.find { |edited_at| edited_at <= signed_at }
  end

  def existing_person_ids
    MigrationPerson.pluck(:id).to_set
  end

  def flagged_keys_for(tag, existing_people)
    if tag == BEHAVIORAL_TAG
      MigrationPerson.where(behavioral_agreement: true).pluck(:id).map { |id| [id, LIFETIME_YEAR] }.to_set
    else
      column = ANNUAL_AGREEMENTS.fetch(tag)
      MigrationPersonEvent.where(column => true).pluck(:person_id, :year)
                          .select { |person_id, _year| existing_people.include?(person_id) }
                          .to_set
    end
  end

  def insert_agreements(rows)
    rows.each_slice(BATCH_SIZE) do |batch|
      MigrationPersonAgreement.insert_all(batch)
    end
  end

  # Copies rows back into the old flags and clears any flag with no row.
  # Uses update_all so person.updated_at is not touched.
  def restore_flags
    signed_lifetime = MigrationPersonAgreement.where(agreement_tag: BEHAVIORAL_TAG, year: LIFETIME_YEAR)
                                              .select(:person_id)
    MigrationPerson.where(behavioral_agreement: false, id: signed_lifetime).update_all(behavioral_agreement: true)
    MigrationPerson.where(behavioral_agreement: true).where.not(id: signed_lifetime).update_all(behavioral_agreement: false)

    annual_pairs = MigrationPersonAgreement.where(agreement_tag: ANNUAL_AGREEMENTS.keys)
                                           .distinct
                                           .pluck(:person_id, :year)
    annual_pairs.each_slice(BATCH_SIZE) do |batch|
      MigrationPersonEvent.insert_all(batch.map { |person_id, year| { person_id:, year: } })
    end

    ANNUAL_AGREEMENTS.each do |tag, column|
      signed = MigrationPersonAgreement.where(agreement_tag: tag).pluck(:person_id, :year).to_set
      flagged = MigrationPersonEvent.where(column => true).pluck(:person_id, :year).to_set

      (signed - flagged).to_a.each_slice(BATCH_SIZE) do |batch|
        MigrationPersonEvent.where([:person_id, :year] => batch).update_all(column => true)
      end
      (flagged - signed).to_a.each_slice(BATCH_SIZE) do |batch|
        MigrationPersonEvent.where([:person_id, :year] => batch).update_all(column => false)
      end
    end
  end

  def data_mentions(keys)
    column = MigrationActionLog.arel_table[:data]
    keys.map { |key| column.matches("%\"#{MigrationActionLog.sanitize_sql_like(key)}\"%") }.reduce(:or)
  end

  def parse_json_object(raw)
    return nil unless raw.is_a?(String) && !raw.empty?

    parsed = JSON.parse(raw)
    parsed if parsed.is_a?(Hash)
  rescue JSON::ParserError
    nil
  end

  def parse_id(value)
    return value if value.is_a?(Integer)
    return nil unless value.is_a?(String)

    Integer(value, 10, exception: false)
  end

  def parse_flag(value)
    case value
    when true, 1, "1", "true" then true
    when false, 0, "0", "false" then false
    end
  end

  def parse_update_flag(value)
    return parse_flag(value[1]) if value.is_a?(Array) && value.size == 2

    parse_flag(value)
  end
end
