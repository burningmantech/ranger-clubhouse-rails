# frozen_string_literal: true

require "test_helper"

class UiSlideOutHelperTest < ActionView::TestCase
  include UiComponents::UiSlideOutHelper
  include ButtonHelper
  include IconHelper
  include ModalHelper

  test "ui_slide_out renders the trigger button and a closed slide-out dialog" do
    render inline: <<~ERB
      <%= ui_slide_out "shortfall-panel", "2 Positions Below Minimum", "2 Below Minimum", :secondary,
                       icon: "triangle-exclamation", class: "text-warning" do %>
        <p>Shortfall table</p>
      <% end %>
    ERB

    assert_select "div[data-controller='dialog']:not([class])" do
      assert_select "button.btn-secondary.text-warning[aria-controls='shortfall-panel']" \
                    "[aria-haspopup='dialog'][data-action='dialog#open']",
                    text: /2 Below Minimum/ do
        assert_select "i.fa-solid.fa-triangle-exclamation"
      end
      assert_select "dialog#shortfall-panel.modal-end[data-dialog-target='dialog']:not([open])" do
        assert_select "h3", text: "2 Positions Below Minimum"
        assert_select "p", text: "Shortfall table"
      end
    end
  end

  test "ui_slide_out applies wrapper_class to the outer div when given" do
    render inline: <<~ERB
      <%= ui_slide_out "details-panel", "Details", "Show Details", :ghost, wrapper_class: "my-2" do %>
        <p>Body</p>
      <% end %>
    ERB

    assert_select "div.my-2[data-controller='dialog']"
  end

  test "ui_about renders a ghost button with circle-info, fixed id, and default wrapper classes" do
    render inline: <<~ERB
      <%= ui_about "About This Report" do %>
        <p>Report notes</p>
      <% end %>
    ERB

    assert_select "div.print\\:hidden.my-4[data-controller='dialog']" do
      assert_select "button.btn-ghost[aria-controls='page-about'][aria-haspopup='dialog']" \
                    "[data-action='dialog#open']",
                    text: /About This Report/ do
        assert_select "i.fa-solid.fa-circle-info"
      end
      assert_select "dialog#page-about.modal-end[data-dialog-target='dialog']:not([open])" do
        assert_select "h3", text: "About This Report"
        assert_select "p", text: "Report notes"
      end
    end
  end

  test "ui_about replaces my-4 when class: is passed, keeping print:hidden" do
    render inline: <<~ERB
      <%= ui_about "How This Page Works", class: "mb-2" do %>
        <p>Instructions</p>
      <% end %>
    ERB

    assert_select "div.print\\:hidden.mb-2[data-controller='dialog']"
    assert_select "div.my-4", count: 0
    assert_select "button.mb-2", count: 0
  end

  test "ui_about with class: nil drops my-4 and keeps print:hidden" do
    render inline: <<~ERB
      <%= ui_about "About This Report", class: nil do %>
        <p>Report notes</p>
      <% end %>
    ERB

    assert_select "div.print\\:hidden[data-controller='dialog']"
    assert_select "div.my-4", count: 0
  end
end
