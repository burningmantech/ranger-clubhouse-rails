# frozen_string_literal: true

require "test_helper"

# The refusals of the /me/tickets write actions that tickets_controller_test.rb
# does not pin word for word.
class Me::TicketsWorkflowsTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper

  setup do
    sign_in_as(person(:active_ranger))
  end

  test "update_status refuses an unknown status" do
    patch me_tickets_document_status_url(access_document(:ar_spt).id), params: { status: "submitted" }

    assert_redirected_to me_tickets_path
    assert_equal "Unknown status action.", flash[:alert]
    assert_equal AccessDocument::QUALIFIED, access_document(:ar_spt).reload.status
  end

  test "update_status refuses an invalid delivery method with its sentence" do
    patch me_tickets_document_status_url(access_document(:ar_spt).id),
          params: { status: "claimed", delivery_method: "carrier_pigeon" }

    assert_equal "Invalid delivery method.", flash[:alert]
  end

  test "bank_tickets refuses once the tickets were sent to Burning Man Ticketing" do
    access_document(:ar_spt).update_column(:status, AccessDocument::SUBMITTED)
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::SUBMITTED)

    patch me_tickets_bank_url

    assert_redirected_to me_tickets_path
    assert_equal "This document has already been sent to Burning Man Ticketing and cannot be changed.", flash[:alert]
  end

  test "update_delivery with a document_id refuses a document that is not a special one" do
    patch me_tickets_delivery_url,
          params: { delivery_method: "will_call", document_id: access_document(:ar_spt).id }

    assert_redirected_to me_tickets_path
    assert_equal "Access document is not a Special Type document.", flash[:alert]
    assert_equal AccessDocument::QUALIFIED, access_document(:ar_spt).reload.status
  end

  test "update_delivery on an already claimed gift says Delivery saved" do
    access_document(:ar_gift).update_column(:status, AccessDocument::CLAIMED)

    patch me_tickets_delivery_url,
          params: { delivery_method: "postal", document_id: access_document(:ar_gift).id }

    assert_equal "Delivery saved.", flash[:notice]
    assert_equal AccessDocument::DELIVERY_POSTAL, access_document(:ar_gift).reload.delivery_method
  end

  test "update_provisions refuses an unknown status, allocated provisions and no earned provisions" do
    patch me_tickets_provisions_url, params: { status: "available" }
    assert_equal "Invalid provision status.", flash[:alert]

    Provision.where(person: person(:active_ranger)).delete_all
    patch me_tickets_provisions_url, params: { status: "claimed" }
    assert_equal "You have no earned provisions.", flash[:alert]

    person(:ranger_with_custom_gender).update_column(:bpguid, "cg-bpguid")
    sign_out
    sign_in_as(person(:ranger_with_custom_gender))
    patch me_tickets_provisions_url, params: { status: "claimed" }
    assert_equal "You have allocated provisions. Earned provisions cannot be adjusted.", flash[:alert]
  end

  test "update_provisions banks earned provisions without a consumed year" do
    patch me_tickets_provisions_url, params: { status: "banked" }

    assert_equal "Provisions banked.", flash[:notice]
    meals = provision(:ar_meals).reload
    assert_equal Provision::BANKED, meals.status
    assert_nil meals.consumed_year
  end

  test "update_lsd refuses an unknown choice, no LSD items, and an item the member does not have" do
    patch me_tickets_lsd_url, params: { choice: "all" }
    assert_redirected_to me_tickets_lsd_path
    assert_equal "Unknown LSD choice.", flash[:alert]

    patch me_tickets_lsd_url, params: { choice: "ticket" }
    assert_equal "You have no LSD items to claim.", flash[:alert]

    vp = AccessDocument.create!(person: person(:active_ranger), type: AccessDocument::VEHICLE_PASS_LSD,
                                status: AccessDocument::QUALIFIED, source_year: Current.year)
    patch me_tickets_lsd_url, params: { choice: "both" }
    assert_equal "You do not have that LSD item available.", flash[:alert]
    assert_equal AccessDocument::QUALIFIED, vp.reload.status
  end

  test "update_lsd answers each choice with its notice" do
    AccessDocument.create!(person: person(:active_ranger), type: AccessDocument::LSD,
                           status: AccessDocument::QUALIFIED, source_year: Current.year)
    AccessDocument.create!(person: person(:active_ranger), type: AccessDocument::VEHICLE_PASS_LSD,
                           status: AccessDocument::QUALIFIED, source_year: Current.year)

    {
      "both" => "LSD Ticket and Vehicle Pass claimed.",
      "ticket" => "LSD Ticket claimed.",
      "pass" => "LSD Vehicle Pass claimed.",
      "none" => "No LSD items claimed."
    }.each do |choice, notice|
      patch me_tickets_lsd_url, params: { choice: }
      assert_equal notice, flash[:notice], choice
    end
  end
end
