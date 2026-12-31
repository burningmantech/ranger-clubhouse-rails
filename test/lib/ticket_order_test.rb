# frozen_string_literal: true

require "test_helper"

class TicketOrderTest < ActiveSupport::TestCase
  FakePackage = Data.define(:access_documents, :gift_items, :lsd_items, :provisions,
                            :provisions_bankable, :provisions_banked, :provision_records,
                            :shift_radios, :radio_groups)
  FakeInfo = Data.define(:spt_cost, :sp_vp_cost, :lsd_cost, :lsd_vp_cost,
                         :mail_standard_price, :mail_priority_price, :sap_so_max)

  def build_doc(type, status: AccessDocument::CLAIMED, delivery_method: AccessDocument::DELIVERY_NONE, id: 1, name: nil)
    AccessDocument.new(id:, type:, status:, delivery_method:, name:)
  end

  def build_presenter(docs: [], gifts: [], lsd_items: [], provisions: nil, provisions_banked: false,
                      spt_cost: 250, sp_vp_cost: 75, lsd_cost: 575, lsd_vp_cost: 150,
                      mail_standard_price: 20, mail_priority_price: 30)
    pkg = FakePackage.new(
      access_documents: docs,
      gift_items: gifts,
      lsd_items:,
      provisions:,
      provisions_bankable: true,
      provisions_banked:,
      provision_records: [],
      shift_radios: 0,
      radio_groups: []
    )
    info = FakeInfo.new(spt_cost:, sp_vp_cost:, lsd_cost:, lsd_vp_cost:,
                        mail_standard_price:, mail_priority_price:, sap_so_max: 3)
    TicketOverviewPresenter.new(pkg, info)
  end

  def build_order(**kwargs)
    TicketOrder.new(build_presenter(**kwargs))
  end

  def build_lsd_order(**kwargs)
    TicketOrder.lsd(build_presenter(**kwargs))
  end

  test "SPT with vehicle pass and mail counts mail once and sums prices" do
    order = build_order(
      docs: [
        build_doc(AccessDocument::SPT, delivery_method: AccessDocument::DELIVERY_POSTAL),
        build_doc(AccessDocument::VEHICLE_PASS_SP, delivery_method: AccessDocument::DELIVERY_POSTAL),
        build_doc(AccessDocument::SAP, delivery_method: AccessDocument::DELIVERY_EMAIL),
        build_doc(AccessDocument::SAPSO, id: 10, delivery_method: AccessDocument::DELIVERY_EMAIL, name: "Sam Okafor")
      ]
    )

    assert_equal %i[ticket pass mail sap sap_so_10], order.lines.map(&:key)
    assert_equal 345, order.total
    mail = order.lines.find { |line| line.key == :mail }
    assert_equal "USPS Standard Mail", mail.name
    assert_equal "One charge for the order", mail.delivery
    assert_equal 20, mail.price
  end

  test "Staff Credential with vehicle pass is 0 and omits separate SAP line" do
    order = build_order(
      docs: [
        build_doc(AccessDocument::STAFF_CREDENTIAL, delivery_method: AccessDocument::DELIVERY_WILL_CALL),
        build_doc(AccessDocument::VEHICLE_PASS_GIFT, delivery_method: AccessDocument::DELIVERY_WILL_CALL),
        build_doc(AccessDocument::SAP, delivery_method: AccessDocument::DELIVERY_EMAIL)
      ]
    )

    assert_equal %i[ticket pass], order.lines.map(&:key)
    assert_equal 0, order.total
    assert_equal ["Will Call at Staff Credentialing", "Will Call at Staff Credentialing"],
                 order.lines.map(&:delivery)
  end

  test "an empty price setting yields nil on the line and nil total" do
    order = build_order(
      docs: [build_doc(AccessDocument::SPT, delivery_method: AccessDocument::DELIVERY_WILL_CALL)],
      spt_cost: nil
    )

    assert_nil order.lines.sole.price
    assert_nil order.total
  end

  FakeMeals = Data.define(:title, :all_eat)

  test "includes claimed gift tickets and never adds a line for provisions, banked or not" do
    provisions = Provision::Package.new(
      have_meals: true,
      meals: FakeMeals.new(title: "All Eats Pass", all_eat: true),
      showers: true,
      event_radios: 1
    )
    gift = build_doc(AccessDocument::GIFT, id: 5, delivery_method: AccessDocument::DELIVERY_PRIORITY)

    order = build_order(gifts: [gift], provisions:, provisions_banked: false)
    assert_equal %i[gift_5], order.lines.map(&:key)
    assert_equal "USPS Priority Mail", order.lines.first.delivery
    assert_equal 0, order.total

    banked_order = build_order(gifts: [gift], provisions:, provisions_banked: true)
    assert_equal %i[gift_5], banked_order.lines.map(&:key)
  end

  test "LSD order lists each claimed item, adds one mail charge, and sums total" do
    order = build_lsd_order(
      lsd_items: [
        build_doc(AccessDocument::LSD, id: 21, delivery_method: AccessDocument::DELIVERY_PRIORITY),
        build_doc(AccessDocument::VEHICLE_PASS_LSD, id: 22, delivery_method: AccessDocument::DELIVERY_PRIORITY),
        build_doc(AccessDocument::LSD, id: 23, status: AccessDocument::QUALIFIED)
      ]
    )

    assert_equal %i[lsd_21 lsd_vp_22 mail], order.lines.map(&:key)
    assert_equal ["LSD Ticket", "LSD Vehicle Pass", "USPS Priority Mail"], order.lines.map(&:name)
    assert_equal "One charge for the order", order.lines.last.delivery
    assert_equal 755, order.total
  end

  test "LSD order with empty price setting returns nil total and empty order returns 0" do
    order = build_lsd_order(
      lsd_items: [build_doc(AccessDocument::VEHICLE_PASS_LSD, id: 30, delivery_method: AccessDocument::DELIVERY_WILL_CALL)],
      lsd_vp_cost: nil
    )

    assert_equal %i[lsd_vp_30], order.lines.map(&:key)
    assert_nil order.lines.sole.price
    assert_nil order.total

    empty = build_lsd_order(lsd_items: [build_doc(AccessDocument::LSD, status: AccessDocument::QUALIFIED)])
    assert_empty empty.lines
    assert_equal 0, empty.total
  end
end
