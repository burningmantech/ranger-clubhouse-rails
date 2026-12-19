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
end
