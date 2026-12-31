# frozen_string_literal: true

require "test_helper"

class UiComponents::ChoiceCardHelperTest < ActionView::TestCase
  test "renders an unselected choice card button with price and body" do
    render inline: <<~ERB
      <%= ui_choice_group labelled_by: "q-1" do %>
        <%= ui_choice_card "Claim Ticket", "/me/tickets/documents/1/status",
                           params: { status: "claimed", step: "ticket" },
                           price: "$250",
                           selected: false,
                           id: "choice-1" do %>
          <span class="block">Billed later.</span>
        <% end %>
      <% end %>
    ERB

    assert_select "div.choice-group[role='group'][aria-labelledby='q-1']"
    assert_select "form[action='/me/tickets/documents/1/status'][data-turbo-action='replace']" do
      assert_select "input[name='_method'][value='patch']", 1
      assert_select "input[name='status'][value='claimed']", 1
      assert_select "input[name='step'][value='ticket']", 1
      assert_select "button#choice-1.choice-card[aria-pressed='false']" do
        assert_select "i.fa-regular.fa-circle"
        assert_select ".heading-title", text: "Claim Ticket"
        assert_select ".choice-price", text: "$250"
        assert_select ".choice-body", text: "Billed later."
      end
    end
  end

  test "renders a selected choice card with primary check and optional confirm" do
    render inline: <<~ERB
      <%= ui_choice_card "No Early Entry", "/me/tickets/documents/2/status",
                         params: { status: "qualified" },
                         selected: true,
                         id: "choice-2",
                         confirm: "Release your Setup Access Pass?" do %>
        <span class="block">Arrive after opening.</span>
      <% end %>
    ERB

    assert_select "form[data-turbo-action='replace'][data-turbo-confirm='Release your Setup Access Pass?']" do
      assert_select "button#choice-2.choice-card.choice-card-on[aria-pressed='true']" do
        assert_select "i.fa-solid.fa-circle-check.text-primary"
      end
    end
  end
end
