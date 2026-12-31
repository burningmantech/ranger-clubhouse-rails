# frozen_string_literal: true

require "test_helper"

class TicketAndProvisionsPackageTest < ActiveSupport::TestCase
  test "tickets lists banked and qualified tickets, never a claimed or submitted one" do
    spt = access_document(:ar_spt)
    listed = lambda do |status|
      spt.update_column(:status, status)
      TicketAndProvisionsPackage.new(spt.person_id).tickets.include?(spt)
    end

    assert listed.call(AccessDocument::QUALIFIED)
    assert listed.call(AccessDocument::BANKED)
    assert_not listed.call(AccessDocument::CLAIMED)
    assert_not listed.call(AccessDocument::SUBMITTED)
  end

  test "lsd_finished_at reads ticketing_lsd_finished_at from person_event" do
    ranger = person(:active_ranger)
    finished_at = Time.zone.local(Current.year, 7, 1, 14, 30, 0)
    event = PersonEvent.first_or_new_for_person_year(ranger.id, Current.year)
    event.update!(ticketing_lsd_finished_at: finished_at)

    package = TicketAndProvisionsPackage.new(ranger.id)
    assert_equal finished_at, package.lsd_finished_at
  end

  test "claimed SAPSO rows of the same year come back in id order" do
    ranger = person(:active_ranger)
    AccessDocument.where(person: ranger, type: AccessDocument::SAPSO).delete_all

    second = AccessDocument.create!(
      id: 768_000,
      person: ranger,
      type: AccessDocument::SAPSO,
      status: AccessDocument::CLAIMED,
      name: "Kim Lee",
      source_year: Current.year,
      delivery_method: AccessDocument::DELIVERY_EMAIL
    )
    first = AccessDocument.create!(
      id: 767_999,
      person: ranger,
      type: AccessDocument::SAPSO,
      status: AccessDocument::CLAIMED,
      name: "Sam Okafor",
      source_year: Current.year,
      delivery_method: AccessDocument::DELIVERY_EMAIL
    )

    package = TicketAndProvisionsPackage.new(ranger.id)
    sapso_ids = package.access_documents.select { |ad| ad.type == AccessDocument::SAPSO }.map(&:id)
    assert_equal [first.id, second.id], sapso_ids
  end

  test "all banked provisions are listed, bankable, and banked" do
    ranger = person(:active_ranger)
    Provision.where(person: ranger).update_all(status: Provision::BANKED)

    package = TicketAndProvisionsPackage.new(ranger.id)
    assert_equal [provision(:ar_meals).id, provision(:ar_radio).id, provision(:ar_shower).id].sort,
                 package.provision_records.map(&:id).sort
    assert package.provisions.present?
    assert package.provisions_bankable
    assert package.provisions_banked
  end

  test "one banked and one available provision lists only the available one and is not banked" do
    ranger = person(:active_ranger)
    provision(:ar_radio).delete
    provision(:ar_meals).update_column(:status, Provision::BANKED)
    provision(:ar_shower).update_column(:status, Provision::AVAILABLE)

    package = TicketAndProvisionsPackage.new(ranger.id)
    assert_equal [provision(:ar_shower).id], package.provision_records.map(&:id)
    assert package.provisions.showers
    assert_not package.provisions.have_meals
    assert package.provisions_bankable
    assert_not package.provisions_banked
  end

  test "an allocated provision with a banked earned one lists both, not bankable and not banked" do
    ranger = person(:ranger_with_custom_gender)
    earned = Provision.create!(
      person: ranger,
      type: Provision::WET_SPOT,
      status: Provision::BANKED,
      is_allocated: false,
      source_year: Current.year,
      expires_on: Date.new(Current.year + 1, 9, 15)
    )

    package = TicketAndProvisionsPackage.new(ranger.id)
    assert_equal [provision(:cg_allocated_meals).id, earned.id].sort,
                 package.provision_records.map(&:id).sort
    assert package.provisions.have_meals
    assert package.provisions.showers
    assert_not package.provisions_bankable
    assert_not package.provisions_banked
  end
end
