# frozen_string_literal: true

# A team's published document, for the pages that list or read one (Me ›
# Agreements, Me › Team Document). `by:` defaults to the test's signed-in @person.
module TeamDocumentTestHelper
  def publish_team_document(team, by: @person, body: "<p>#{team.title} publishes this for its members.</p>")
    Document.create!(**Document.association_for(team), description: "#{team.title} Resources", body:,
                     person_create_id: by.id, person_update_id: by.id)
  end
end
