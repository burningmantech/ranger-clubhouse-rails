# frozen_string_literal: true

module TeamsPositions::TeamDocumentsHelper
  # "Updated Jun 18, 2026 by Lantern": who last saved the document, and when.
  # An old row may lack the dates; the saver is named even once deleted.
  def team_document_updated(document)
    at = document.updated_at || document.created_at
    by = person_display_name(document.person_update, document.person_update_id, blank: nil)
    return nil unless at || by

    ["Updated", (mdy_format(at) if at), ("by #{by}" if by)].compact.join(" ")
  end

  # One team's row on the index. Most teams have no document, so saying so is
  # the row's ordinary text; only a team no longer active earns a badge.
  def team_document_row(team, document)
    ui_drill_down_row teams_positions_team_document_path(team), team.title,
                      id: "team-#{team.id}",
                      meta: document ? team_document_updated(document) : "No document yet",
                      badges: [(ui_badge("Inactive", :secondary, size: "base") unless team.active)]
  end
end
