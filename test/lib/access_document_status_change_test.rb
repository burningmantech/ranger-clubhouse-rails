# frozen_string_literal: true

require "test_helper"

# Exercises the money-path cascades in AccessDocumentStatusChange: claiming a
# ticket banks the person's other tickets and releases the mismatched vehicle
# pass, banking the last available ticket reverts a dangling claimed pass, and
# every illegal transition raises the domain error. Audit rows are expected on
# every change.
class AccessDocumentStatusChangeTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::TimeHelpers

  setup do
    travel_to Time.zone.local(Time.zone.now.year, 4, 8, 12, 0, 0)
    Current.reset
  end

  teardown do
    Current.reset
    travel_back
  end

  def change(document, status, person: person(:active_ranger))
    AccessDocumentStatusChange.new(person_id: person.id, document: document, status: status).call
  end

  # --- Claim Staff Credential ----------------------------------------------

  test "claiming a Staff Credential banks other tickets and releases the SP vehicle pass" do
    before = ActionLog.count

    change(access_document(:ar_staff_credential), AccessDocument::CLAIMED)

    assert_equal AccessDocument::CLAIMED, access_document(:ar_staff_credential).reload.status
    assert_equal AccessDocument::BANKED, access_document(:ar_spt).reload.status,
                 "the other regular ticket should be banked"
    assert_equal AccessDocument::QUALIFIED, access_document(:ar_vp_sp).reload.status,
                 "the SP vehicle pass should be released"
    assert_equal AccessDocument::CLAIMED, access_document(:ar_vp_gift).reload.status,
                 "the Gift vehicle pass should be untouched by a Staff Credential claim"

    assert_operator ActionLog.count, :>, before, "audit rows should be written"
    assert ActionLog.exists?(event: "access-document-update", target_person_id: person(:active_ranger).id)
  end

  # --- Claim SP ticket -----------------------------------------------------

  test "claiming an SP ticket banks the Staff Credential and releases the Gift vehicle pass" do
    change(access_document(:ar_spt), AccessDocument::CLAIMED)

    assert_equal AccessDocument::CLAIMED, access_document(:ar_spt).reload.status
    assert_equal AccessDocument::BANKED, access_document(:ar_staff_credential).reload.status
    assert_equal AccessDocument::QUALIFIED, access_document(:ar_vp_gift).reload.status,
                 "the Gift vehicle pass should be released"
    assert_equal AccessDocument::CLAIMED, access_document(:ar_vp_sp).reload.status,
                 "the SP vehicle pass should be untouched by an SP ticket claim"
  end

  test "switching between two SPTs syncs a claimed SP vehicle pass delivery method to the newly claimed SPT" do
    ranger = person(:active_ranger)
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::BANKED)
    access_document(:ar_vp_gift).update_column(:status, AccessDocument::QUALIFIED)

    spt_one = access_document(:ar_spt)
    spt_one.update_columns(status: AccessDocument::CLAIMED, delivery_method: AccessDocument::DELIVERY_POSTAL)

    vp_sp = access_document(:ar_vp_sp)
    vp_sp.update_columns(status: AccessDocument::CLAIMED, delivery_method: AccessDocument::DELIVERY_POSTAL)

    spt_two = AccessDocument.create!(
      person_id: ranger.id,
      type: AccessDocument::SPT,
      status: AccessDocument::QUALIFIED,
      source_year: Current.year - 1,
      expiry_date: Date.new(Current.year + 2, 9, 15),
      delivery_method: AccessDocument::DELIVERY_NONE
    )

    change(spt_two, AccessDocument::CLAIMED)

    assert_equal AccessDocument::CLAIMED, spt_two.reload.status
    assert_equal AccessDocument::BANKED, spt_one.reload.status
    assert_equal AccessDocument::CLAIMED, vp_sp.reload.status
    assert_equal AccessDocument::DELIVERY_NONE, vp_sp.delivery_method,
                 "the SP vehicle pass must take the newly claimed SPT's delivery method"
  end

  # --- Anti-gaming: banking the last ticket reverts a claimed pass ---------

  test "banking the last available ticket reverts a claimed vehicle pass to qualified" do
    before = ActionLog.count

    change(access_document(:ig_staff_credential), AccessDocument::BANKED, person: person(:inactive_ranger))

    assert_equal AccessDocument::BANKED, access_document(:ig_staff_credential).reload.status
    assert_equal AccessDocument::QUALIFIED, access_document(:ig_vp_sp).reload.status,
                 "with no available ticket the claimed vehicle pass must revert"

    assert_operator ActionLog.count, :>, before, "audit rows should be written"
  end

  # --- Illegal transitions -------------------------------------------------

  test "banking a non-regular ticket raises InvalidTransition" do
    assert_raises(AccessDocumentStatusChange::InvalidTransition) do
      change(access_document(:ar_sap), AccessDocument::BANKED)
    end
  end

  test "qualifying a document that is not a SAP, vehicle pass, or gift raises InvalidTransition" do
    assert_raises(AccessDocumentStatusChange::InvalidTransition) do
      change(access_document(:ar_spt), AccessDocument::QUALIFIED)
    end
  end

  test "claiming an SO SAP directly raises InvalidTransition even when own early entry is claimed" do
    access_document(:ar_sap).update_column(:status, AccessDocument::CLAIMED)
    qualified_so = AccessDocument.create!(
      person: person(:active_ranger),
      type: AccessDocument::SAPSO,
      status: AccessDocument::QUALIFIED,
      name: "Sam Okafor",
      delivery_method: AccessDocument::DELIVERY_EMAIL,
      source_year: Current.year
    )

    error = assert_raises(AccessDocumentStatusChange::InvalidTransition) do
      change(qualified_so, AccessDocument::CLAIMED)
    end

    assert_equal "SAPs for significant others are claimed on the Setup Access Passes step.", error.message
    assert_equal AccessDocument::QUALIFIED, qualified_so.reload.status
  end

  test "declining a qualified releasable document marks it declined and is idempotent" do
    sap = access_document(:ar_sap)
    assert_equal AccessDocument::QUALIFIED, sap.status
    assert_not sap.declined?

    change(sap, AccessDocument::QUALIFIED)

    assert_equal AccessDocument::QUALIFIED, sap.reload.status
    assert sap.declined?
    audit = ActionLog.where(event: "access-document-update", target_person_id: person(:active_ranger).id)
                     .order(:id)
                     .last
    assert_equal "declined", audit.message

    assert_no_difference ["ActionLog.count", "AccessDocumentChange.count"] do
      change(sap, AccessDocument::QUALIFIED)
    end
  end

  test "releasing a claimed document sets declined, claiming clears it, and automatic pass release leaves it false" do
    sap = access_document(:ar_sap)
    change(sap, AccessDocument::CLAIMED)
    assert_not sap.reload.declined?

    change(sap, AccessDocument::QUALIFIED)
    assert_equal AccessDocument::QUALIFIED, sap.reload.status
    assert sap.declined?

    change(sap, AccessDocument::CLAIMED)
    assert_equal AccessDocument::CLAIMED, sap.reload.status
    assert_not sap.declined?

    # Automatic release when banking the ticket leaves the vehicle pass undeclined.
    change(access_document(:ig_staff_credential), AccessDocument::BANKED, person: person(:inactive_ranger))
    vp = access_document(:ig_vp_sp).reload
    assert_equal AccessDocument::QUALIFIED, vp.status
    assert_not vp.declined?
  end

  test "qualifying a banked or cancelled releasable document raises InvalidTransition" do
    vp = access_document(:ar_vp_sp)
    vp.update_column(:status, AccessDocument::BANKED)
    error = assert_raises(AccessDocumentStatusChange::InvalidTransition) do
      change(vp, AccessDocument::QUALIFIED)
    end
    assert_equal "Document is not claimed.", error.message

    vp.update_column(:status, AccessDocument::CANCELLED)
    assert_raises(AccessDocumentStatusChange::InvalidTransition) do
      change(vp, AccessDocument::QUALIFIED)
    end
  end

  test "an unknown status action raises InvalidTransition" do
    assert_raises(AccessDocumentStatusChange::InvalidTransition) do
      change(access_document(:ar_staff_credential), "frobnicate")
    end
  end

  test "a document not owned by the person raises InvalidTransition" do
    assert_raises(AccessDocumentStatusChange::InvalidTransition) do
      # ig_staff_credential belongs to inactive_ranger, not active_ranger
      change(access_document(:ig_staff_credential), AccessDocument::CLAIMED)
    end
  end

  # --- Vehicle pass claim rules --------------------------------------------

  test "claiming an SP vehicle pass is refused while the SPT is only qualified" do
    vp = access_document(:ar_vp_sp)
    vp.update_column(:status, AccessDocument::QUALIFIED)

    error = assert_raises(AccessDocumentStatusChange::InvalidTransition) do
      change(vp, AccessDocument::CLAIMED)
    end

    assert_equal "Claim your Special Price Ticket first. This Vehicle Pass goes with it.", error.message
    assert_equal AccessDocument::QUALIFIED, vp.reload.status
  end

  test "claiming an SP vehicle pass is refused while the SPT is banked" do
    vp = access_document(:ar_vp_sp)
    vp.update_column(:status, AccessDocument::QUALIFIED)
    access_document(:ar_spt).update_column(:status, AccessDocument::BANKED)

    error = assert_raises(AccessDocumentStatusChange::InvalidTransition) do
      change(vp, AccessDocument::CLAIMED)
    end

    assert_equal "Claim your Special Price Ticket first. This Vehicle Pass goes with it.", error.message
    assert_equal AccessDocument::QUALIFIED, vp.reload.status
  end

  test "claiming an SP vehicle pass is refused with a claimed Staff Credential" do
    vp = access_document(:ar_vp_sp)
    vp.update_column(:status, AccessDocument::QUALIFIED)
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::CLAIMED)
    access_document(:ar_spt).update_column(:status, AccessDocument::BANKED)

    error = assert_raises(AccessDocumentStatusChange::InvalidTransition) do
      change(vp, AccessDocument::CLAIMED)
    end

    assert_equal "Claim your Special Price Ticket first. This Vehicle Pass goes with it.", error.message
    assert_equal AccessDocument::QUALIFIED, vp.reload.status
  end

  test "claiming a Gift vehicle pass is refused with a claimed SPT" do
    vp = access_document(:ar_vp_gift)
    vp.update_column(:status, AccessDocument::QUALIFIED)
    access_document(:ar_spt).update_column(:status, AccessDocument::CLAIMED)
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::BANKED)

    error = assert_raises(AccessDocumentStatusChange::InvalidTransition) do
      change(vp, AccessDocument::CLAIMED)
    end

    assert_equal "Claim your Staff Credential first. This Vehicle Pass goes with it.", error.message
    assert_equal AccessDocument::QUALIFIED, vp.reload.status
  end

  test "claiming a Gift vehicle pass with a claimed Staff Credential stores it as will call" do
    vp = access_document(:ar_vp_gift)
    vp.update_columns(status: AccessDocument::QUALIFIED, delivery_method: AccessDocument::DELIVERY_NONE)
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::CLAIMED)
    access_document(:ar_spt).update_column(:status, AccessDocument::BANKED)

    change(vp, AccessDocument::CLAIMED)

    vp.reload
    assert_equal AccessDocument::CLAIMED, vp.status
    assert_equal AccessDocument::DELIVERY_WILL_CALL, vp.delivery_method
  end

  test "claiming an SP vehicle pass takes the claimed SPT delivery method" do
    vp = access_document(:ar_vp_sp)
    vp.update_columns(status: AccessDocument::QUALIFIED, delivery_method: AccessDocument::DELIVERY_NONE)
    access_document(:ar_spt).update_columns(status: AccessDocument::CLAIMED, delivery_method: AccessDocument::DELIVERY_POSTAL)

    change(vp, AccessDocument::CLAIMED)

    vp.reload
    assert_equal AccessDocument::CLAIMED, vp.status
    assert_equal AccessDocument::DELIVERY_POSTAL, vp.delivery_method
  end

  test "re-claiming an SP vehicle pass whose delivery differs from its SPT syncs delivery without logging declined" do
    access_document(:ar_spt).update_columns(status: AccessDocument::CLAIMED, delivery_method: AccessDocument::DELIVERY_POSTAL)
    vp = access_document(:ar_vp_sp)
    vp.update_columns(status: AccessDocument::CLAIMED, delivery_method: AccessDocument::DELIVERY_WILL_CALL, declined: false)
    access_document(:ar_vp_gift).update_column(:status, AccessDocument::QUALIFIED)

    assert_difference "ActionLog.where(event: 'access-document-update', target_person_id: person(:active_ranger).id).count", 1 do
      change(vp, AccessDocument::CLAIMED)
    end

    vp.reload
    assert_equal AccessDocument::CLAIMED, vp.status
    assert_equal AccessDocument::DELIVERY_POSTAL, vp.delivery_method
    assert_not vp.declined?

    audit = ActionLog.where(event: "access-document-update", target_person_id: person(:active_ranger).id)
                     .order(:id)
                     .last
    assert_not_equal "declined", audit.message
  end

  test "switching from a claimed SPT to a Staff Credential releases the SP vehicle pass" do
    access_document(:ar_spt).update_column(:status, AccessDocument::CLAIMED)
    access_document(:ar_vp_sp).update_columns(status: AccessDocument::CLAIMED, delivery_method: AccessDocument::DELIVERY_POSTAL)
    access_document(:ar_vp_gift).update_column(:status, AccessDocument::QUALIFIED)

    change(access_document(:ar_staff_credential), AccessDocument::CLAIMED)

    assert_equal AccessDocument::CLAIMED, access_document(:ar_staff_credential).reload.status
    assert_equal AccessDocument::BANKED, access_document(:ar_spt).reload.status
    assert_equal AccessDocument::QUALIFIED, access_document(:ar_vp_sp).reload.status
    assert_equal AccessDocument::DELIVERY_NONE, access_document(:ar_vp_sp).delivery_method
  end

  test "switching from a claimed Staff Credential to an SPT releases the Gift vehicle pass" do
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::CLAIMED)
    access_document(:ar_vp_gift).update_columns(status: AccessDocument::CLAIMED, delivery_method: AccessDocument::DELIVERY_WILL_CALL)
    access_document(:ar_vp_sp).update_column(:status, AccessDocument::QUALIFIED)

    change(access_document(:ar_spt), AccessDocument::CLAIMED)

    assert_equal AccessDocument::CLAIMED, access_document(:ar_spt).reload.status
    assert_equal AccessDocument::BANKED, access_document(:ar_staff_credential).reload.status
    assert_equal AccessDocument::QUALIFIED, access_document(:ar_vp_gift).reload.status
    assert_equal AccessDocument::DELIVERY_NONE, access_document(:ar_vp_gift).delivery_method
  end

  # --- Early entry and SO SAP cascades -------------------------------------

  test "releasing the member's SAP cancels claimed SO SAPs and leaves qualified SO SAPs alone" do
    access_document(:ar_sap).update_column(:status, AccessDocument::CLAIMED)
    qualified_so = AccessDocument.create!(
      person: person(:active_ranger),
      type: AccessDocument::SAPSO,
      status: AccessDocument::QUALIFIED,
      name: "Qualified SO",
      delivery_method: AccessDocument::DELIVERY_EMAIL,
      source_year: Current.year
    )

    changed = change(access_document(:ar_sap), AccessDocument::QUALIFIED)

    assert_equal AccessDocument::QUALIFIED, access_document(:ar_sap).reload.status
    assert_equal AccessDocument::CANCELLED, access_document(:ar_sapso).reload.status
    assert_equal AccessDocument::QUALIFIED, qualified_so.reload.status
    assert_not_includes changed.map(&:id), qualified_so.id
  end

  test "releasing the member's SAP leaves SO SAPs alone when a claimed Staff Credential still gives early entry" do
    access_document(:ar_sap).update_column(:status, AccessDocument::CLAIMED)
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::CLAIMED)

    change(access_document(:ar_sap), AccessDocument::QUALIFIED)

    assert_equal AccessDocument::QUALIFIED, access_document(:ar_sap).reload.status
    assert_equal AccessDocument::CLAIMED, access_document(:ar_sapso).reload.status
  end

  test "banking a Staff Credential cancels SO SAPs when there is no claimed SAP" do
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::CLAIMED)

    change(access_document(:ar_staff_credential), AccessDocument::BANKED)

    assert_equal AccessDocument::BANKED, access_document(:ar_staff_credential).reload.status
    assert_equal AccessDocument::CANCELLED, access_document(:ar_sapso).reload.status
  end

  test "releasing a gift ticket leaves a mismatched vehicle pass and SO SAPs alone" do
    gift = access_document(:ar_gift)
    gift.update_column(:status, AccessDocument::CLAIMED)

    change(gift, AccessDocument::QUALIFIED)

    assert_equal AccessDocument::QUALIFIED, gift.reload.status
    assert_equal AccessDocument::CLAIMED, access_document(:ar_vp_sp).reload.status
    assert_equal AccessDocument::CLAIMED, access_document(:ar_vp_gift).reload.status
    assert_equal AccessDocument::CLAIMED, access_document(:ar_sapso).reload.status
  end

  # --- Submitted documents -------------------------------------------------

  test "a submitted ticket cannot be changed" do
    spt = access_document(:ar_spt)
    spt.update_column(:status, AccessDocument::SUBMITTED)

    [AccessDocument::BANKED, AccessDocument::CLAIMED, AccessDocument::QUALIFIED].each do |status|
      assert_raises(AccessDocumentStatusChange::InvalidTransition) do
        change(spt, status)
      end
    end

    assert_equal AccessDocument::SUBMITTED, spt.reload.status
  end

  test "a submitted ticket blocks claiming a second regular ticket" do
    access_document(:ar_spt).update_column(:status, AccessDocument::SUBMITTED)

    error = assert_raises(AccessDocumentStatusChange::InvalidTransition) do
      change(access_document(:ar_staff_credential), AccessDocument::CLAIMED)
    end

    assert_equal "Your other ticket has already been sent to Burning Man Ticketing. Only one can be used each year.",
                 error.message
    assert_equal AccessDocument::QUALIFIED, access_document(:ar_staff_credential).reload.status
    assert_equal AccessDocument::SUBMITTED, access_document(:ar_spt).reload.status
  end

  # --- LSD items -----------------------------------------------------------

  test "an LSD ticket can be claimed and released on its own and cannot be banked" do
    lsd = AccessDocument.create!(
      person: person(:active_ranger),
      type: AccessDocument::LSD,
      status: AccessDocument::QUALIFIED,
      delivery_method: AccessDocument::DELIVERY_NONE,
      source_year: Current.year
    )

    change(lsd, AccessDocument::CLAIMED)
    assert_equal AccessDocument::CLAIMED, lsd.reload.status

    assert_raises(AccessDocumentStatusChange::InvalidTransition) do
      change(lsd, AccessDocument::BANKED)
    end

    change(lsd, AccessDocument::QUALIFIED)
    assert_equal AccessDocument::QUALIFIED, lsd.reload.status
    assert_equal AccessDocument::DELIVERY_NONE, lsd.delivery_method
  end

  test "an LSD vehicle pass can be claimed and released without an LSD ticket and cannot be banked" do
    lsd_vp = AccessDocument.create!(
      person: person(:active_ranger),
      type: AccessDocument::VEHICLE_PASS_LSD,
      status: AccessDocument::QUALIFIED,
      delivery_method: AccessDocument::DELIVERY_NONE,
      source_year: Current.year
    )

    change(lsd_vp, AccessDocument::CLAIMED)
    assert_equal AccessDocument::CLAIMED, lsd_vp.reload.status

    assert_raises(AccessDocumentStatusChange::InvalidTransition) do
      change(lsd_vp, AccessDocument::BANKED)
    end

    change(lsd_vp, AccessDocument::QUALIFIED)
    assert_equal AccessDocument::QUALIFIED, lsd_vp.reload.status
    assert_equal AccessDocument::DELIVERY_NONE, lsd_vp.delivery_method
  end

  test "call returns the other documents changed and gives released passes one audit reason" do
    access_document(:ar_spt).update_column(:status, AccessDocument::CLAIMED)
    access_document(:ar_vp_sp).update_column(:status, AccessDocument::CLAIMED)
    access_document(:ar_vp_gift).update_column(:status, AccessDocument::QUALIFIED)

    changed = change(access_document(:ar_staff_credential), AccessDocument::CLAIMED)

    assert_equal [access_document(:ar_spt).id, access_document(:ar_vp_sp).id].sort, changed.map(&:id).sort
    audit = ActionLog.where(event: "access-document-update", target_person_id: person(:active_ranger).id)
                     .order(:id)
                     .last
    assert_equal "its ticket is no longer claimed", audit.message
  end

  test "claiming an already-claimed document changes nothing and raises nothing" do
    access_document(:ar_spt).update_column(:status, AccessDocument::CLAIMED)
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::BANKED)
    access_document(:ar_vp_gift).update_column(:status, AccessDocument::QUALIFIED)

    assert_no_difference "ActionLog.count" do
      changed = change(access_document(:ar_spt), AccessDocument::CLAIMED)
      assert_empty changed
    end
  end
end
