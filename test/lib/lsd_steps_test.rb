# frozen_string_literal: true

require "test_helper"

class LsdStepsTest < ActiveSupport::TestCase
  FakePackage = Data.define(:access_documents, :gift_items, :lsd_items, :provisions,
                            :provisions_bankable, :provisions_banked, :provision_records,
                            :shift_radios, :radio_groups, :finished_at, :lsd_finished_at)
  FakeInfo = Data.define(:lsd_cost, :lsd_vp_cost, :mail_standard_price, :mail_priority_price)

  def build_doc(type, status: AccessDocument::QUALIFIED, delivery_method: AccessDocument::DELIVERY_NONE)
    AccessDocument.new(type:, status:, delivery_method:)
  end

  def build_steps(lsd_items:, lsd_finished_at: nil, selected: nil)
    pkg = FakePackage.new(
      access_documents: [],
      gift_items: [],
      lsd_items:,
      provisions: nil,
      provisions_bankable: true,
      provisions_banked: false,
      provision_records: [],
      shift_radios: 0,
      radio_groups: [],
      finished_at: nil,
      lsd_finished_at:
    )
    info = FakeInfo.new(lsd_cost: 575, lsd_vp_cost: 150, mail_standard_price: 20, mail_priority_price: 30)
    LsdSteps.new(TicketOverviewPresenter.new(pkg, info), selected:)
  end

  def step_of(steps, key)
    steps.list.find { |step| step.key == key }
  end

  test "items step covers every state" do
    # Unclaimed, unfinished -> needed
    s = build_steps(lsd_items: [build_doc(AccessDocument::LSD), build_doc(AccessDocument::VEHICLE_PASS_LSD)])
    assert_equal [:needed, "Claim or leave"], [step_of(s, :items).state, step_of(s, :items).status]
    assert_equal [:items], s.missing.map(&:key)

    # Both claimed -> done
    s = build_steps(lsd_items: [
      build_doc(AccessDocument::LSD, status: AccessDocument::CLAIMED),
      build_doc(AccessDocument::VEHICLE_PASS_LSD, status: AccessDocument::CLAIMED)
    ])
    assert_equal [:done, "Ticket and Vehicle Pass"], [step_of(s, :items).state, step_of(s, :items).status]

    # Ticket only -> done
    s = build_steps(lsd_items: [
      build_doc(AccessDocument::LSD, status: AccessDocument::CLAIMED),
      build_doc(AccessDocument::VEHICLE_PASS_LSD, status: AccessDocument::QUALIFIED)
    ])
    assert_equal [:done, "Ticket Only"], [step_of(s, :items).state, step_of(s, :items).status]

    # Vehicle Pass only -> done
    s = build_steps(lsd_items: [build_doc(AccessDocument::VEHICLE_PASS_LSD, status: AccessDocument::CLAIMED)])
    assert_equal [:done, "Vehicle Pass Only"], [step_of(s, :items).state, step_of(s, :items).status]

    # None claimed and finished -> done
    s = build_steps(lsd_items: [build_doc(AccessDocument::LSD)], lsd_finished_at: Time.zone.now)
    assert_equal [:done, "None claimed"], [step_of(s, :items).state, step_of(s, :items).status]
  end

  test "delivery step covers every state" do
    # Nothing claimed, unfinished -> later
    s = build_steps(lsd_items: [build_doc(AccessDocument::LSD)])
    assert_equal [:later, "After your items"], [step_of(s, :delivery).state, step_of(s, :delivery).status]

    # Nothing claimed, finished -> none
    s = build_steps(lsd_items: [build_doc(AccessDocument::LSD)], lsd_finished_at: Time.zone.now)
    assert_equal [:none, "Nothing to deliver"], [step_of(s, :delivery).state, step_of(s, :delivery).status]
    assert_empty s.missing

    # Claimed without delivery -> needed
    s = build_steps(lsd_items: [build_doc(AccessDocument::LSD, status: AccessDocument::CLAIMED)])
    assert_equal [:needed, "Choose how"], [step_of(s, :delivery).state, step_of(s, :delivery).status]
    assert_equal [:delivery], s.missing.map(&:key)

    # Claimed with each delivery method -> done
    {
      AccessDocument::DELIVERY_WILL_CALL => "Will Call Pickup",
      AccessDocument::DELIVERY_POSTAL => "USPS Standard Mail",
      AccessDocument::DELIVERY_PRIORITY => "USPS Priority Mail"
    }.each do |method, label|
      s = build_steps(lsd_items: [
        build_doc(AccessDocument::LSD, status: AccessDocument::CLAIMED, delivery_method: method),
        build_doc(AccessDocument::VEHICLE_PASS_LSD, status: AccessDocument::CLAIMED, delivery_method: method)
      ])
      assert_equal [:done, label], [step_of(s, :delivery).state, step_of(s, :delivery).status]
      assert_empty s.missing
    end
  end

  test "current, position, and following select the right step" do
    items = [build_doc(AccessDocument::LSD, status: AccessDocument::CLAIMED)]
    s = build_steps(lsd_items: items)
    assert_equal :delivery, s.current.key
    assert_equal 2, s.position
    assert_nil s.following

    s2 = build_steps(lsd_items: items, selected: "items")
    assert_equal :items, s2.current.key
    assert_equal 1, s2.position
    assert_equal :delivery, s2.following.key

    # Unknown selected falls back to first needed step
    s3 = build_steps(lsd_items: items, selected: "bogus")
    assert_equal :delivery, s3.current.key
  end
end
