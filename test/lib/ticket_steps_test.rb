# frozen_string_literal: true

require "test_helper"

class TicketStepsTest < ActiveSupport::TestCase
  FakePackage = Data.define(:access_documents, :gift_items, :lsd_items, :provisions,
                            :provisions_bankable, :provisions_banked, :provision_records,
                            :shift_radios, :radio_groups)
  FakeInfo = Data.define(:spt_cost, :sp_vp_cost, :mail_standard_price, :mail_priority_price, :sap_so_max)

  def build_doc(type, status: AccessDocument::QUALIFIED, delivery_method: AccessDocument::DELIVERY_NONE, name: nil, declined: false)
    AccessDocument.new(type:, status:, delivery_method:, name:, declined:)
  end

  def build_steps(docs: [], gifts: [], provisions: nil, provisions_bankable: true, provisions_banked: false,
                  provision_records: [], shift_radios: 0, radio_groups: [], selected: nil)
    pkg = FakePackage.new(
      access_documents: docs,
      gift_items: gifts,
      lsd_items: [],
      provisions:,
      provisions_bankable:,
      provisions_banked:,
      provision_records:,
      shift_radios:,
      radio_groups:
    )
    info = FakeInfo.new(spt_cost: 250, sp_vp_cost: 75, mail_standard_price: 20, mail_priority_price: 30, sap_so_max: 3)
    presenter = TicketOverviewPresenter.new(pkg, info)
    TicketSteps.new(presenter, selected:)
  end

  def step_of(steps, key)
    steps.list.find { |step| step.key == key }
  end

  FakeMeals = Data.define(:title, :all_eat)

  def fake_provisions
    Provision::Package.new(have_meals: true, meals: FakeMeals.new(title: "All Eats Pass", all_eat: true))
  end

  # --- Event Ticket --------------------------------------------------------

  test "ticket step covers every state" do
    # Qualified -> needed
    s = build_steps(docs: [build_doc(AccessDocument::SPT)])
    assert_equal [:needed, "Claim or bank"], [step_of(s, :ticket).state, step_of(s, :ticket).status]

    # Claimed SPT -> done
    s = build_steps(docs: [build_doc(AccessDocument::SPT, status: AccessDocument::CLAIMED)])
    assert_equal [:done, "Special Price Ticket claimed"], [step_of(s, :ticket).state, step_of(s, :ticket).status]

    # Claimed Staff Credential -> done
    s = build_steps(docs: [build_doc(AccessDocument::STAFF_CREDENTIAL, status: AccessDocument::CLAIMED)])
    assert_equal [:done, "Staff Credential claimed"], [step_of(s, :ticket).state, step_of(s, :ticket).status]

    # Submitted -> done
    s = build_steps(docs: [build_doc(AccessDocument::SPT, status: AccessDocument::SUBMITTED)])
    assert_equal [:done, "Sent to Burning Man Ticketing"], [step_of(s, :ticket).state, step_of(s, :ticket).status]

    # All banked -> done
    s = build_steps(docs: [build_doc(AccessDocument::SPT, status: AccessDocument::BANKED)])
    assert_equal [:done, "Banked"], [step_of(s, :ticket).state, step_of(s, :ticket).status]

    # No regular ticket -> none
    s = build_steps(docs: [build_doc(AccessDocument::SAP)])
    assert_equal [:none, "None earned"], [step_of(s, :ticket).state, step_of(s, :ticket).status]
  end

  # --- Vehicle Pass --------------------------------------------------------

  test "pass step is omitted without a regular ticket or vehicle pass, and covers every state" do
    s = build_steps(docs: [build_doc(AccessDocument::SAP)])
    assert_nil step_of(s, :pass)

    # No ticket in use, qualified -> later
    s = build_steps(docs: [build_doc(AccessDocument::SPT), build_doc(AccessDocument::VEHICLE_PASS_SP)])
    assert_equal [:later, "After your ticket"], [step_of(s, :pass).state, step_of(s, :pass).status]

    # All tickets banked -> later
    s = build_steps(docs: [build_doc(AccessDocument::SPT, status: AccessDocument::BANKED), build_doc(AccessDocument::VEHICLE_PASS_SP)])
    assert_equal [:later, "Needs a claimed ticket"], [step_of(s, :pass).state, step_of(s, :pass).status]

    # Claimed SPT, no matching SP pass (only Gift pass) -> none
    s = build_steps(docs: [build_doc(AccessDocument::SPT, status: AccessDocument::CLAIMED), build_doc(AccessDocument::VEHICLE_PASS_GIFT)])
    assert_equal [:none, "None available"], [step_of(s, :pass).state, step_of(s, :pass).status]

    # Claimed SPT, matching SP pass qualified -> open
    s = build_steps(docs: [build_doc(AccessDocument::SPT, status: AccessDocument::CLAIMED), build_doc(AccessDocument::VEHICLE_PASS_SP)])
    assert_equal [:open, "Your choice"], [step_of(s, :pass).state, step_of(s, :pass).status]

    # Claimed SPT, matching SP pass declined -> done "Not claimed"
    s = build_steps(docs: [build_doc(AccessDocument::SPT, status: AccessDocument::CLAIMED),
                           build_doc(AccessDocument::VEHICLE_PASS_SP, declined: true)])
    assert_equal [:done, "Not claimed"], [step_of(s, :pass).state, step_of(s, :pass).status]

    # Claimed pass -> done
    s = build_steps(docs: [build_doc(AccessDocument::SPT, status: AccessDocument::CLAIMED),
                           build_doc(AccessDocument::VEHICLE_PASS_SP, status: AccessDocument::CLAIMED)])
    assert_equal [:done, "Claimed"], [step_of(s, :pass).state, step_of(s, :pass).status]
  end

  # --- Delivery ------------------------------------------------------------

  test "delivery step is omitted without a regular ticket, and covers every state" do
    s = build_steps(docs: [build_doc(AccessDocument::SAP)])
    assert_nil step_of(s, :delivery)

    # Qualified ticket -> later
    s = build_steps(docs: [build_doc(AccessDocument::SPT)])
    assert_equal [:later, "After your ticket"], [step_of(s, :delivery).state, step_of(s, :delivery).status]

    # All banked -> later
    s = build_steps(docs: [build_doc(AccessDocument::SPT, status: AccessDocument::BANKED)])
    assert_equal [:later, "Nothing to deliver"], [step_of(s, :delivery).state, step_of(s, :delivery).status]

    # Staff Credential claimed -> done
    s = build_steps(docs: [build_doc(AccessDocument::STAFF_CREDENTIAL, status: AccessDocument::CLAIMED,
                                     delivery_method: AccessDocument::DELIVERY_WILL_CALL)])
    assert_equal [:done, "Will Call, set for you"], [step_of(s, :delivery).state, step_of(s, :delivery).status]

    # SPT without delivery -> needed
    s = build_steps(docs: [build_doc(AccessDocument::SPT, status: AccessDocument::CLAIMED)])
    assert_equal [:needed, "Choose how"], [step_of(s, :delivery).state, step_of(s, :delivery).status]

    # SPT with each delivery method -> done
    {
      AccessDocument::DELIVERY_WILL_CALL => "Will Call Pickup",
      AccessDocument::DELIVERY_POSTAL => "USPS Standard Mail",
      AccessDocument::DELIVERY_PRIORITY => "USPS Priority Mail"
    }.each do |method, label|
      s = build_steps(docs: [build_doc(AccessDocument::SPT, status: AccessDocument::CLAIMED, delivery_method: method)])
      assert_equal [:done, label], [step_of(s, :delivery).state, step_of(s, :delivery).status]
    end
  end

  # --- Setup Access Passes -------------------------------------------------

  test "early step covers every state and SO SAP count" do
    # No SAP or SC -> none
    s = build_steps(docs: [])
    assert_equal [:none, "None on file"], [step_of(s, :early).state, step_of(s, :early).status]

    # SC qualified, no SAP -> later
    s = build_steps(docs: [build_doc(AccessDocument::STAFF_CREDENTIAL)])
    assert_equal [:later, "After your ticket"], [step_of(s, :early).state, step_of(s, :early).status]

    # SAP qualified -> open
    s = build_steps(docs: [build_doc(AccessDocument::SAP)])
    assert_equal [:open, "Your choice"], [step_of(s, :early).state, step_of(s, :early).status]

    # SAP declined -> done "Not claimed"
    s = build_steps(docs: [build_doc(AccessDocument::SAP, declined: true)])
    assert_equal [:done, "Not claimed"], [step_of(s, :early).state, step_of(s, :early).status]

    # SAP claimed alone -> done "Yours"
    s = build_steps(docs: [build_doc(AccessDocument::SAP, status: AccessDocument::CLAIMED)])
    assert_equal [:done, "Yours"], [step_of(s, :early).state, step_of(s, :early).status]

    # SAP claimed + 1 other -> "Yours + 1 other"
    s = build_steps(docs: [build_doc(AccessDocument::SAP, status: AccessDocument::CLAIMED),
                           build_doc(AccessDocument::SAPSO, status: AccessDocument::CLAIMED, name: "Sam")])
    assert_equal [:done, "Yours + 1 other"], [step_of(s, :early).state, step_of(s, :early).status]

    # Staff Credential claimed + 2 others -> "Included for you + 2 others"
    s = build_steps(docs: [build_doc(AccessDocument::STAFF_CREDENTIAL, status: AccessDocument::CLAIMED),
                           build_doc(AccessDocument::SAPSO, status: AccessDocument::CLAIMED, name: "Sam"),
                           build_doc(AccessDocument::SAPSO, status: AccessDocument::CLAIMED, name: "Kim")])
    assert_equal [:done, "Included for you + 2 others"], [step_of(s, :early).state, step_of(s, :early).status]

    # Early entry in use + 1 qualified SO SAP -> open "1 other not claimed"
    s = build_steps(docs: [build_doc(AccessDocument::SAP, status: AccessDocument::CLAIMED),
                           build_doc(AccessDocument::SAPSO, status: AccessDocument::QUALIFIED, name: "Sam")])
    assert_equal [:open, "1 other not claimed"], [step_of(s, :early).state, step_of(s, :early).status]

    # Early entry in use + 2 qualified SO SAPs (even with a claimed one) -> open "2 others not claimed"
    s = build_steps(docs: [build_doc(AccessDocument::STAFF_CREDENTIAL, status: AccessDocument::CLAIMED),
                           build_doc(AccessDocument::SAPSO, status: AccessDocument::CLAIMED, name: "Alex"),
                           build_doc(AccessDocument::SAPSO, status: AccessDocument::QUALIFIED, name: "Sam"),
                           build_doc(AccessDocument::SAPSO, status: AccessDocument::QUALIFIED, name: "Kim")])
    assert_equal [:open, "2 others not claimed"], [step_of(s, :early).state, step_of(s, :early).status]
  end

  # --- Provisions ----------------------------------------------------------

  test "provisions step covers every state and radio grants only" do
    s = build_steps(docs: [])
    assert_nil step_of(s, :provisions)

    # Radio grants only -> done "Set for this event"
    s = build_steps(docs: [], shift_radios: 1)
    assert_equal [:done, "Set for this event"], [step_of(s, :provisions).state, step_of(s, :provisions).status]

    # Allocated (not bankable) -> done "Set for this event"
    s = build_steps(docs: [], provisions: fake_provisions, provisions_bankable: false)
    assert_equal [:done, "Set for this event"], [step_of(s, :provisions).state, step_of(s, :provisions).status]

    # Banked -> done "Banked"
    s = build_steps(docs: [], provisions: fake_provisions, provisions_banked: true)
    assert_equal [:done, "Banked"], [step_of(s, :provisions).state, step_of(s, :provisions).status]

    # Undecided (available) -> open "Use or bank"
    available_rec = Provision.new(type: Provision::MEALS, status: Provision::AVAILABLE, is_allocated: false)
    s = build_steps(docs: [], provisions: fake_provisions, provision_records: [available_rec])
    assert_equal [:open, "Use or bank"], [step_of(s, :provisions).state, step_of(s, :provisions).status]

    # Claimed -> done "Using this year"
    claimed_rec = Provision.new(type: Provision::MEALS, status: Provision::CLAIMED, is_allocated: false)
    s = build_steps(docs: [], provisions: fake_provisions, provision_records: [claimed_rec])
    assert_equal [:done, "Using this year"], [step_of(s, :provisions).state, step_of(s, :provisions).status]
  end

  # --- Gift Ticket ---------------------------------------------------------

  test "gift step is shown only with gift items and covers qualified, declined, and claimed" do
    s = build_steps(docs: [])
    assert_nil step_of(s, :gift)

    s = build_steps(docs: [], gifts: [build_doc(AccessDocument::GIFT)])
    assert_equal [:open, "Your choice"], [step_of(s, :gift).state, step_of(s, :gift).status]

    s = build_steps(docs: [], gifts: [build_doc(AccessDocument::GIFT, declined: true)])
    assert_equal [:done, "Not claimed"], [step_of(s, :gift).state, step_of(s, :gift).status]

    s = build_steps(docs: [], gifts: [build_doc(AccessDocument::GIFT, status: AccessDocument::CLAIMED)])
    assert_equal [:done, "Claimed"], [step_of(s, :gift).state, step_of(s, :gift).status]

    # Two gifts: one claimed and one declined -> done "Claimed"
    s = build_steps(docs: [], gifts: [
      build_doc(AccessDocument::GIFT, status: AccessDocument::CLAIMED),
      build_doc(AccessDocument::GIFT, declined: true)
    ])
    assert_equal [:done, "Claimed"], [step_of(s, :gift).state, step_of(s, :gift).status]

    # Two gifts: one declined and one unanswered -> open "Your choice"
    s = build_steps(docs: [], gifts: [
      build_doc(AccessDocument::GIFT, declined: true),
      build_doc(AccessDocument::GIFT)
    ])
    assert_equal [:open, "Your choice"], [step_of(s, :gift).state, step_of(s, :gift).status]
  end

  # --- current, position, following, missing -------------------------------

  test "current chooses selected when valid, else first needed/open, else first" do
    docs = [
      build_doc(AccessDocument::SPT, status: AccessDocument::CLAIMED),
      build_doc(AccessDocument::VEHICLE_PASS_SP),
      build_doc(AccessDocument::SAP)
    ]

    # Selected valid step wins
    s = build_steps(docs:, selected: "early")
    assert_equal :early, s.current.key
    assert_equal 4, s.position

    # Unknown selected falls back to first needed/open (pass is open before delivery is needed)
    s = build_steps(docs:, selected: "bogus")
    assert_equal :pass, s.current.key
    assert_equal 2, s.position

    # All done -> falls back to first step
    done_docs = [
      build_doc(AccessDocument::STAFF_CREDENTIAL, status: AccessDocument::CLAIMED, delivery_method: AccessDocument::DELIVERY_WILL_CALL),
      build_doc(AccessDocument::VEHICLE_PASS_GIFT, status: AccessDocument::CLAIMED, delivery_method: AccessDocument::DELIVERY_WILL_CALL)
    ]
    s = build_steps(docs: done_docs)
    assert_equal :ticket, s.current.key
  end

  test "following skips later steps and missing lists only needed steps" do
    docs = [
      build_doc(AccessDocument::SPT),
      build_doc(AccessDocument::VEHICLE_PASS_SP),
      build_doc(AccessDocument::SAP)
    ]
    s = build_steps(docs:, selected: "ticket")

    # pass and delivery are :later, so following skips straight to :early
    assert_equal :early, s.following.key
    assert_equal [:ticket], s.missing.map(&:key)

    # Once SPT is claimed without delivery, delivery is :needed
    claimed_docs = [
      build_doc(AccessDocument::SPT, status: AccessDocument::CLAIMED),
      build_doc(AccessDocument::VEHICLE_PASS_SP),
      build_doc(AccessDocument::SAP)
    ]
    s2 = build_steps(docs: claimed_docs, selected: "early")
    assert_nil s2.following
    assert_equal [:delivery], s2.missing.map(&:key)
  end
end
