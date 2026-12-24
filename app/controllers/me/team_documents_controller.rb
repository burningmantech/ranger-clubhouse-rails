# frozen_string_literal: true

# Me › Team Document (Ember teams-and-positions and the me/agreements "Team Info
# Documents" block): the one document a team publishes for its members, read by
# one of them. Upstream (Membership::retrieveForPerson) sends the body only to
# the person viewing themself, so membership is the whole gate -- no role, and
# not team management. The body is read here and nowhere else: the Mentor team's
# runs to megabytes, so the summary that links here never selects it.
class Me::TeamDocumentsController < ApplicationController
  layout "me"

  def show
    @team = current_user.team.find(params.expect(:id))
    @document = Document.find_by(Document.association_for(@team))
    # Reached from Operational Summary or from Me › Agreements, and returned only to
    # one of those two: `from` is a whitelist, never the referer.
    @back_to = params[:from] == "agreements" ? ["Agreements", me_agreements_path]
                                             : ["Operational Summary", me_operational_summary_path]
  end
end
