# frozen_string_literal: true

class ProspectiveApplicationNote < ApplicationRecord
  self.table_name = "prospective_application_note"
  # The `type` column is a note type, not an STI discriminator.
  self.inheritance_column = nil

  TYPE_RRN = "rrn"
  TYPE_VC = "vc"
  TYPE_VC_FLAG = "vc-flag"
  TYPE_VC_COMMENT = "vc-comment"

  ALL_TYPES = [TYPE_RRN, TYPE_VC, TYPE_VC_FLAG, TYPE_VC_COMMENT].freeze

  belongs_to :person, optional: true
  belongs_to :prospective_application

  validates :note, presence: { message: "Please enter some text." }
  validates :type, inclusion: { in: ALL_TYPES }

  # Any VC may edit or delete any note, whoever wrote it (owner's ruling,
  # 2026-12-31), so each edit and delete goes in the application's audit log
  # with who did it and what the note said.
  after_update :log_edit, if: :saved_change_to_note?
  after_destroy :log_delete

  # Each side of a logged note is cut to this, so a long note's entry still
  # fits the log's 64 KB column and never fails the edit it records.
  LOGGED_NOTE_BYTES = 15_000

  def self.find_note_for_application!(application_id, note_id)
    where(prospective_application_id: application_id).find(note_id)
  end

  private

  def log_edit = log_change(ProspectiveApplicationLog::ACTION_NOTE_UPDATED, saved_change_to_note)

  def log_delete = log_change(ProspectiveApplicationLog::ACTION_NOTE_DELETED, [note, nil])

  def log_change(action, change)
    ProspectiveApplicationLog.record(
      prospective_application_id, action,
      { "written_by" => person&.callsign,
        "note" => change.map { |text| text&.truncate_bytes(LOGGED_NOTE_BYTES) } }.compact
    )
  end
end
