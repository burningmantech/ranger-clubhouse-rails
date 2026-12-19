# frozen_string_literal: true

require "test_helper"

class ProspectiveApplicationIncompleteTest < ActiveSupport::TestCase
  test "full_name joins present name parts and display_name falls back to email" do
    named = ProspectiveApplication.new(first_name: "Alice", last_name: "Applicant", email: "alice@example.com")
    assert_equal "Alice Applicant", named.full_name
    assert_equal "Alice Applicant", named.display_name

    first_only = ProspectiveApplication.new(first_name: "Alice", last_name: "", email: "alice@example.com")
    assert_equal "Alice", first_only.full_name
    assert_equal "Alice", first_only.display_name

    nameless = ProspectiveApplication.new(first_name: "", last_name: "", email: "stranger@example.com")
    assert_equal "", nameless.full_name
    assert_equal "stranger@example.com", nameless.display_name
  end

  test "source_label distinguishes Salesforce imports from web form applications" do
    from_id = ProspectiveApplication.new(salesforce_id: "a01SF9001", salesforce_name: "")
    assert from_id.salesforce_application?
    assert_equal "Salesforce", from_id.source_label

    from_name = ProspectiveApplication.new(salesforce_id: "", salesforce_name: "R-1001")
    assert from_name.salesforce_application?
    assert_equal "Salesforce", from_name.source_label

    web = ProspectiveApplication.new(salesforce_id: "", salesforce_name: "")
    assert_not web.salesforce_application?
    assert_equal "Web Form", web.source_label
  end

  test "last_updated_at prefers updated_by_person_at and falls back to updated_at" do
    vc_time = Time.zone.local(2026, 4, 10, 9, 0, 0)
    row_time = Time.zone.local(2026, 4, 12, 14, 30, 0)

    vc_edited = ProspectiveApplication.new(updated_by_person_at: vc_time, updated_at: row_time)
    assert_equal vc_time, vc_edited.last_updated_at

    applicant_edited = ProspectiveApplication.new(updated_by_person_at: nil, updated_at: row_time)
    assert_equal row_time, applicant_edited.last_updated_at

    unstamped = ProspectiveApplication.new(updated_by_person_at: nil, updated_at: nil)
    assert_nil unstamped.last_updated_at
  end
end
