# frozen_string_literal: true

# Autocomplete JSON for a select's Find by Callsign lookup
# (shared/_callsign_lookup, callsign_lookup_controller). Each page decides for
# itself whom it offers and passes the matching people here.
module CallsignSuggestions
  extend ActiveSupport::Concern

  private

  def callsign_query
    params[:q].is_a?(String) ? params[:q].strip.first(50) : ""
  end

  def render_callsign_suggestions(people, query:, mode:)
    items = people.map do |person|
      html = render_to_string(partial: "autocomplete/item", formats: [:html],
                              locals: { icon: :user, title: person.callsign, lines: [person.status] })
      { id: "#{mode}-#{person.id}", label: person.callsign, value: person.id.to_s, html: }
    end

    render json: Autocomplete::ResponseBuilder.build(
      query:, mode:,
      adapter_result: { items:, flat_item_ids: items.pluck(:id), empty_text: "No callsigns matched." }
    )
  end
end
