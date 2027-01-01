# frozen_string_literal: true

require "test_helper"

class UiComponents::ActionBoxHelperTest < ActionView::TestCase
  test "button_data goes to the button and not onto the box" do
    render inline: <<~ERB
      <%= action_box(title: "Release", description: "Let it go", url: "/release", icon: "arrows-rotate",
                     options: { id: "release-box", button_data: { turbo_method: :post } }) %>
    ERB

    assert_select "div#release-box:not([button_data])" do
      assert_select "a[href='/release'][data-turbo-method='post']", 1
    end
  end
end
