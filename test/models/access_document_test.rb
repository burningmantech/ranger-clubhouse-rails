# frozen_string_literal: true

require "test_helper"

class AccessDocumentTest < ActiveSupport::TestCase
  # The note is prepended to the comments in before_save, after the column
  # check has run, so the model measures the room it will take beforehand.
  test "a comment the comments column cannot hold is refused before saving" do
    document = access_document(:ar_staff_credential)
    document.additional_comments = "x" * 66_000

    assert_not document.save
    assert_equal ["The comment is too long to save with the comments already on this document. Shorten it and try again."],
                 document.errors[:additional_comments]

    document.additional_comments = "Handed over at the gate."
    assert document.save, document.errors.full_messages.join(" ")
    assert_includes document.reload.comments, "Handed over at the gate."
  end

  test "an LSD item saved as qualified stays qualified with no delivery method" do
    [AccessDocument::LSD, AccessDocument::VEHICLE_PASS_LSD].each do |type|
      document = AccessDocument.create!(
        person: person(:active_ranger),
        type:,
        status: AccessDocument::QUALIFIED,
        delivery_method: AccessDocument::DELIVERY_POSTAL,
        source_year: Current.year
      )

      assert_equal AccessDocument::QUALIFIED, document.reload.status, type
      assert_equal AccessDocument::DELIVERY_NONE, document.delivery_method, type
    end
  end

  test "a Gift Vehicle Pass is will call when claimed or submitted and none when qualified" do
    vp = AccessDocument.create!(
      person: person(:active_ranger),
      type: AccessDocument::VEHICLE_PASS_GIFT,
      status: AccessDocument::QUALIFIED,
      delivery_method: AccessDocument::DELIVERY_POSTAL,
      source_year: Current.year
    )
    assert_equal AccessDocument::DELIVERY_NONE, vp.reload.delivery_method

    vp.update!(status: AccessDocument::CLAIMED)
    assert_equal AccessDocument::DELIVERY_WILL_CALL, vp.reload.delivery_method

    vp.update!(status: AccessDocument::QUALIFIED)
    assert_equal AccessDocument::DELIVERY_NONE, vp.reload.delivery_method
  end

  test "early_entry? is true only with a claimed or submitted SAP or Staff Credential" do
    ranger = person(:active_ranger)
    assert_not AccessDocument.early_entry?(ranger.id)

    access_document(:ar_sap).update_column(:status, AccessDocument::CLAIMED)
    assert AccessDocument.early_entry?(ranger.id)

    access_document(:ar_sap).update_column(:status, AccessDocument::QUALIFIED)
    access_document(:ar_staff_credential).update_column(:status, AccessDocument::SUBMITTED)
    assert AccessDocument.early_entry?(ranger.id)

    access_document(:ar_staff_credential).update_column(:status, AccessDocument::BANKED)
    assert_not AccessDocument.early_entry?(ranger.id)
  end
end
