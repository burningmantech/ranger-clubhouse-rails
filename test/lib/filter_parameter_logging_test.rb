# frozen_string_literal: true

require "test_helper"

# The same list masks the Rails log, the Request Log's refused payloads and the Error Log.
class FilterParameterLoggingTest < ActiveSupport::TestCase
  test "setting values and contact details are masked, and near-miss keys are not" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    masked = %w[value home_phone alt_phone street1 street2 apt zip emergency_contact sms_number
                card_number camp_location latitude longitude]
    kept = %w[values value_type apartment zipper city]

    params = filter.filter({ "setting" => { "value" => "AC0123" }, "person" => (masked + kept).index_with("x") })

    assert_equal "[FILTERED]", params["setting"]["value"]
    masked.each { |key| assert_equal "[FILTERED]", params["person"][key], "#{key} should be masked" }
    kept.each { |key| assert_equal "x", params["person"][key], "#{key} should be kept" }
  end
end
