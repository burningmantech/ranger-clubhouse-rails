# frozen_string_literal: true

require "test_helper"
require "ostruct"

class DashboardTasks::DashboardTicketsPartialTest < ActionView::TestCase
  include IconHelper

  def render_partial(tickets:, ticketing_open: true)
    step = OpenStruct.new(payload: DashboardTaskResult::Payload.new(tickets:, ticketing_open:))
    render partial: "dashboard_tasks/dashboard_tickets", locals: { step:, facts: nil }
  end

  def build_tickets(**overrides)
    OpenStruct.new({
      claimed: [],
      banked_count: 0,
      qualified_count: 0,
      provision_items: nil,
      not_finished: false,
      lsd_waiting: false
    }.merge(overrides))
  end

  test "renders unfinished ticketing with calm wording" do
    html = render_partial(tickets: build_tickets(not_finished: true), ticketing_open: true)

    assert_includes html, "Your ticketing is not finished."
    assert_includes html, "Confirm your choices, or you may not be able to attend."
    assert_no_match(/Ticketing incomplete!/, html)
    assert_no_match(/Finish all steps/, html)
    assert_includes html, "Go To Tickets &amp; Stuff"
  end

  test "renders unclaimed regular tickets state" do
    html = render_partial(tickets: build_tickets(qualified_count: 1), ticketing_open: true)

    assert_includes html, "Items unclaimed or not banked."
    assert_includes html, "To claim or adjust"
  end

  test "renders LSD items waiting with link to /me/tickets/lsd while open" do
    claimed = [AccessDocument.new(type: AccessDocument::STAFF_CREDENTIAL, status: AccessDocument::CLAIMED)]
    html = render_partial(tickets: build_tickets(claimed:, lsd_waiting: true), ticketing_open: true)

    assert_includes html, "Staff Credential (also your SAP)"
    assert_includes html, "LSD items are waiting for you."
    assert_includes html, "Go To LSD Items"
    assert_includes html, me_tickets_lsd_path
  end

  test "renders LSD items waiting alone without saying no tickets claimed yet" do
    html = render_partial(tickets: build_tickets(lsd_waiting: true), ticketing_open: true)

    assert_includes html, "LSD items are waiting for you."
    assert_includes html, "Go To LSD Items"
    assert_no_match(/No tickets claimed yet/, html)
  end

  test "renders claimed items, provisions, and banked count when completed" do
    claimed = [
      AccessDocument.new(type: AccessDocument::SPT, status: AccessDocument::CLAIMED),
      AccessDocument.new(type: AccessDocument::SAPSO, status: AccessDocument::CLAIMED, name: "Sam Okafor")
    ]
    provisions = [Provision.new(type: Provision::WET_SPOT)]
    html = render_partial(
      tickets: build_tickets(claimed:, provision_items: provisions, banked_count: 1),
      ticketing_open: true
    )

    assert_includes html, "2 items claimed:"
    assert_includes html, "Special Price Ticket"
    assert_includes html, "Sam Okafor"
    assert_includes html, "Wet Spot Access"
    assert_includes html, "1 item banked."
    assert_no_match(/LSD items are waiting/, html)
  end

  test "renders closed state without LSD waiting callout or link" do
    claimed = [AccessDocument.new(type: AccessDocument::SPT, status: AccessDocument::CLAIMED)]
    html = render_partial(tickets: build_tickets(claimed:, lsd_waiting: true), ticketing_open: false)

    assert_includes html, "Questions?"
    assert_includes html, "Special Price Ticket"
    assert_no_match(/LSD items are waiting/, html)
    assert_no_match(/Go To LSD Items/, html)
  end

  test "renders no tickets claimed state when nothing is claimed or waiting" do
    html = render_partial(tickets: build_tickets, ticketing_open: true)

    assert_includes html, "No tickets claimed yet."
  end
end
