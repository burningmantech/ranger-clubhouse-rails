# frozen_string_literal: true

class ProspectiveApplicationLog < ApplicationRecord
  self.table_name = "prospective_application_log"

  # Application was imported from Salesforce
  ACTION_APPLICATION_LINK_SENT = "application-link-sent"
  ACTION_CREATED = "created"
  ACTION_EMAIL_VERIFICATION_SENT = "email-verification-sent"
  ACTION_EMAILED = "emailed"
  ACTION_IMPORTED = "imported"
  # A VC edited or deleted a note (ProspectiveApplicationNote).
  ACTION_NOTE_DELETED = "note-deleted"
  ACTION_NOTE_UPDATED = "note-updated"
  ACTION_UPDATED = "updated"

  serialize :data, coder: JSON

  belongs_to :person, optional: true
  belongs_to :prospective_application

  def self.record(application_id, action, data = nil)
    create!(
      prospective_application_id: application_id,
      action: action,
      person_id: Current.person_id,
      data: data.presence
    )
  end

  # Columns whose logged values are person ids.
  PERSON_COLUMNS = %w[assigned_person_id review_person_id].freeze

  # Resolve every person id appearing in the given logs (who an application
  # was assigned to, who reviewed it, who rejected its handles) to a callsign,
  # in one query, for the audit log's display.
  def self.callsign_map(logs)
    ids = logs.flat_map do |log|
      next [] unless log.data.is_a?(Hash)

      rejections = Array(log.data["rejected_handles"]).flatten.grep(Hash)
      log.data.values_at(*PERSON_COLUMNS).flatten + rejections.pluck("rejected_by_id")
    end
    Person.where(id: ids.compact.uniq).pluck(:id, :callsign).to_h
  end
end
