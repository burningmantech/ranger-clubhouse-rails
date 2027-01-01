# frozen_string_literal: true

require "test_helper"

class TicketChoicesTest < ActiveSupport::TestCase
  setup do
    @person = person(:active_ranger)
    @choices = TicketChoices.new(@person.id, TicketingInfo.new)
  end

  def assert_refused(message, &)
    error = assert_raises(AccessDocumentStatusChange::InvalidTransition, &)
    assert_equal message, error.message
  end

  def create_lsd(type, status: AccessDocument::QUALIFIED, delivery_method: AccessDocument::DELIVERY_NONE)
    AccessDocument.create!(person: @person, type:, status:, delivery_method:, source_year: Current.year)
  end

  # --- change_status -------------------------------------------------------

  test "change_status banks a ticket and returns what the state machine changed" do
    changed = @choices.change_status(access_document(:ar_spt), AccessDocument::BANKED, nil)

    assert_equal AccessDocument::BANKED, access_document(:ar_spt).reload.status
    assert_includes changed.map(&:id), access_document(:ar_vp_sp).id
  end

  test "change_status claiming with a delivery method sets delivery on the SPT and its Vehicle Pass" do
    @choices.change_status(access_document(:ar_spt), AccessDocument::CLAIMED, AccessDocument::DELIVERY_POSTAL)

    assert_equal AccessDocument::DELIVERY_POSTAL, access_document(:ar_spt).reload.delivery_method
    assert_equal AccessDocument::DELIVERY_POSTAL, access_document(:ar_vp_sp).reload.delivery_method
  end

  test "change_status passes on the state machine's refusal" do
    assert_raises(AccessDocumentStatusChange::InvalidTransition) do
      @choices.change_status(access_document(:ar_spt), AccessDocument::QUALIFIED, nil)
    end
    assert_equal AccessDocument::QUALIFIED, access_document(:ar_spt).reload.status
  end

  # --- bank_tickets --------------------------------------------------------

  test "bank_tickets banks every regular ticket and counts them" do
    count, changed = @choices.bank_tickets

    assert_equal 2, count
    assert_equal AccessDocument::BANKED, access_document(:ar_spt).reload.status
    assert_equal AccessDocument::BANKED, access_document(:ar_staff_credential).reload.status
    assert(changed.any? { |doc| doc.id == access_document(:ar_vp_sp).id })
  end

  test "bank_tickets refuses once the tickets were submitted" do
    access_document(:ar_spt).update_column(:status, AccessDocument::SUBMITTED)
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::SUBMITTED)

    assert_refused("This document has already been sent to Burning Man Ticketing and cannot be changed.") do
      @choices.bank_tickets
    end
  end

  # --- delivery ------------------------------------------------------------

  test "claim_and_set_delivery claims a gift, keeps its delivery, and says it was newly claimed" do
    assert @choices.claim_and_set_delivery(access_document(:ar_gift).id, AccessDocument::DELIVERY_WILL_CALL)

    gift = access_document(:ar_gift).reload
    assert_equal AccessDocument::CLAIMED, gift.status
    assert_equal AccessDocument::DELIVERY_WILL_CALL, gift.delivery_method
    assert_not @choices.claim_and_set_delivery(gift.id, AccessDocument::DELIVERY_POSTAL)
  end

  test "claim_and_set_delivery refuses a document that is not special" do
    assert_refused("Access document is not a Special Type document.") do
      @choices.claim_and_set_delivery(access_document(:ar_spt).id, AccessDocument::DELIVERY_POSTAL)
    end
  end

  test "set_delivery_for_all sets the claimed SPT and its claimed SP Vehicle Pass" do
    access_document(:ar_spt).update_column(:status, AccessDocument::CLAIMED)

    @choices.set_delivery_for_all(AccessDocument::DELIVERY_PRIORITY)

    assert_equal AccessDocument::DELIVERY_PRIORITY, access_document(:ar_spt).reload.delivery_method
    assert_equal AccessDocument::DELIVERY_PRIORITY, access_document(:ar_vp_sp).reload.delivery_method
  end

  test "set_delivery_for_all refuses without a claimed SPT, naming a claimed Staff Credential" do
    assert_refused("Claim your Special Price Ticket first.") do
      @choices.set_delivery_for_all(AccessDocument::DELIVERY_POSTAL)
    end

    access_document(:ar_staff_credential).update_column(:status, AccessDocument::CLAIMED)
    assert_refused("A Staff Credential is always picked up at Will Call.") do
      @choices.set_delivery_for_all(AccessDocument::DELIVERY_POSTAL)
    end
  end

  # --- update_sap_so -------------------------------------------------------

  test "update_sap_so creates, renames and cancels SO SAPs, skipping an empty new slot" do
    access_document(:ar_sap).update_column(:status, AccessDocument::CLAIMED)
    sapso = access_document(:ar_sapso)

    @choices.update_sap_so([{ id: sapso.id, name: " Renamed SO " }, { id: "new", name: "" }])
    assert_equal "Renamed SO", sapso.reload.name
    assert_equal AccessDocument::CLAIMED, sapso.status

    assert_difference -> { AccessDocument.so_sap_count(@person.id) }, 1 do
      @choices.update_sap_so([{ id: "new", name: "Second SO" }])
    end

    @choices.update_sap_so([{ id: sapso.id, name: "" }])
    assert_equal AccessDocument::CANCELLED, sapso.reload.status
  end

  test "update_sap_so refuses each forbidden row" do
    assert_refused("Claim your Setup Access Pass or Staff Credential first. SAPs for significant others need yours.") do
      @choices.update_sap_so([{ id: "new", name: "Second SO" }])
    end

    assert_refused("Not a Significant Other SAP document.") do
      @choices.update_sap_so([{ id: access_document(:ar_spt).id, name: "" }])
    end

    access_document(:ar_sapso).update_column(:status, AccessDocument::CANCELLED)
    assert_refused("That pass can no longer be changed.") do
      @choices.update_sap_so([{ id: access_document(:ar_sapso).id, name: "Back Again" }])
    end
  end

  test "update_sap_so refuses a new pass over the limit" do
    access_document(:ar_sap).update_column(:status, AccessDocument::CLAIMED)
    max = TicketingInfo.new.sap_so_max
    (max - AccessDocument.so_sap_count(@person.id)).times { |i| AccessDocument.create_so_sap(@person.id, Current.year, "SO #{i}") }

    assert_refused("New pass would exceed the limit of #{max} allowed SO SAP passes.") do
      @choices.update_sap_so([{ id: "new", name: "One Too Many" }])
    end
  end

  # --- update_provisions ---------------------------------------------------

  test "update_provisions claims earned provisions for this year" do
    @choices.update_provisions(Provision::CLAIMED)

    meals = provision(:ar_meals).reload
    assert_equal Provision::CLAIMED, meals.status
    assert_equal Current.year, meals.consumed_year
  end

  test "update_provisions refuses with nothing earned and with allocated provisions" do
    Provision.where(person: @person).delete_all
    assert_refused("You have no earned provisions.") { @choices.update_provisions(Provision::BANKED) }

    other = TicketChoices.new(person(:ranger_with_custom_gender).id, TicketingInfo.new)
    assert_refused("You have allocated provisions. Earned provisions cannot be adjusted.") do
      other.update_provisions(Provision::CLAIMED)
    end
  end

  # --- LSD -----------------------------------------------------------------

  test "update_lsd claims the chosen item, carries an existing delivery, and none stamps finished" do
    ticket = create_lsd(AccessDocument::LSD)
    pass = create_lsd(AccessDocument::VEHICLE_PASS_LSD)
    person_event = PersonEvent.first_or_new_for_person_year(@person.id, Current.year)

    @choices.update_lsd("ticket", person_event)
    assert_equal AccessDocument::CLAIMED, ticket.reload.status
    assert_equal AccessDocument::QUALIFIED, pass.reload.status
    assert_nil person_event.ticketing_lsd_finished_at

    @choices.update_lsd_delivery(AccessDocument::DELIVERY_POSTAL)
    @choices.update_lsd("both", person_event)
    assert_equal AccessDocument::CLAIMED, pass.reload.status
    assert_equal AccessDocument::DELIVERY_POSTAL, pass.delivery_method

    @choices.update_lsd("none", person_event)
    assert_equal AccessDocument::QUALIFIED, ticket.reload.status
    assert_equal AccessDocument::QUALIFIED, pass.reload.status
    assert_not_nil PersonEvent.find_for_person_year(@person.id, Current.year).ticketing_lsd_finished_at
  end

  test "update_lsd refuses with no LSD items and for an item the member does not have" do
    person_event = PersonEvent.first_or_new_for_person_year(@person.id, Current.year)
    assert_refused("You have no LSD items to claim.") { @choices.update_lsd("ticket", person_event) }

    create_lsd(AccessDocument::VEHICLE_PASS_LSD)
    assert_refused("You do not have that LSD item available.") { @choices.update_lsd("both", person_event) }
  end

  test "update_lsd_delivery sets claimed LSD items only and refuses while none is claimed" do
    assert_refused("Claim your LSD items first.") { @choices.update_lsd_delivery(AccessDocument::DELIVERY_POSTAL) }

    ticket = create_lsd(AccessDocument::LSD, status: AccessDocument::CLAIMED)
    pass = create_lsd(AccessDocument::VEHICLE_PASS_LSD)
    @choices.update_lsd_delivery(AccessDocument::DELIVERY_WILL_CALL)

    assert_equal AccessDocument::DELIVERY_WILL_CALL, ticket.reload.delivery_method
    assert_equal AccessDocument::DELIVERY_NONE, pass.reload.delivery_method
  end
end
