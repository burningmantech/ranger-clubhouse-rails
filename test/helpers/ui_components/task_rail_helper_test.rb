# frozen_string_literal: true

require "test_helper"

class UiComponents::TaskRailHelperTest < ActionView::TestCase
  include IconHelper

  FakeTask = Data.define(:key, :title, :status, :state)

  test "ui_task_rail_link renders the review-line link with current state and turbo replace" do
    task = FakeTask.new(key: :ticket, title: "Event Ticket", status: "Claim or bank", state: :needed)

    render inline: <<~ERB, locals: { task: }
      <%= ui_task_rail_link task, "/me/tickets?step=ticket", current: true, class: "rail-row", data: { step: :ticket } %>
    ERB

    assert_select "a.review-line.rail-row[href='/me/tickets?step=ticket'][aria-current='true']" \
                  "[data-turbo-action='replace'][data-step='ticket']" do
      assert_select "i.fa-solid.fa-circle-exclamation.icon-warning"
      assert_select "span.text-heading", text: "Event Ticket"
      assert_select "span.text-body", text: "Claim or bank"
    end
  end

  test "ui_task_rail_link mutes later and none rows and supports state icon override" do
    task = FakeTask.new(key: :pass, title: "Vehicle Pass", status: "After your ticket", state: :later)

    render inline: <<~ERB, locals: { task: }
      <%= ui_task_rail_link task, "/me/tickets?step=pass", current: false, state: :next %>
    ERB

    assert_select "a.review-line:not([aria-current])" do
      assert_select "i.fa-solid.fa-arrow-right.text-primary"
      assert_select "span.text-stone-muted", text: "Vehicle Pass"
      assert_select "span.text-stone-muted", text: "After your ticket"
    end
  end

  test "task_state_icon renders every state with its accessible label" do
    {
      done: ["fa-circle-check", "Done"],
      next: ["fa-arrow-right", "Next"],
      needed: ["fa-circle-exclamation", "Needs you"],
      open: ["fa-circle", "To do"],
      none: ["fa-circle-minus", "Nothing to do"],
      later: ["fa-clock", "Later"]
    }.each do |state, (icon_class, label)|
      html = task_state_icon(state)
      assert_includes html, icon_class, state
      assert_includes html, label, state
    end
  end
end
