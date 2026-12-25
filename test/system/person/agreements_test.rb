# frozen_string_literal: true

require "application_system_test_case"

class Person::AgreementsTest < ApplicationSystemTestCase
  setup do
    @admin = person(:auditor_ranger)
    @target = person(:active_ranger)

    ensure_role(Role::ADMIN, "Admin")
    grant_role(@admin, Role::ADMIN)

    PersonAgreement.where(person_id: @target.id).delete_all
    Document.find_or_create_by!(
      association_type: Document::TYPE_AGREEMENT,
      association_key: Document::MOTORPOOL_POLICY_TAG
    ) do |doc|
      doc.description = "Vehicle Use Protocol Agreement"
      doc.body = "<p>Drive safely.</p>"
      doc.person_create_id = @admin.id
      doc.person_update_id = @admin.id
    end

    sign_in(@admin)
  end

  test "admin records and then deletes a signature through the confirmation dialogs" do
    visit person_agreements_path(@target)

    within("tbody tr", text: "Vehicle Use Protocol Agreement") do
      click_link "Record Signature"
    end

    assert_selector "dialog[open]", text: "Record Signature"
    assert_selector "dialog[open]",
                    text: "Record #{@target.callsign}'s signature on the Vehicle Use Protocol Agreement? " \
                          "You will be shown as the person who signed it."
    accept_confirm_dialog

    assert_text "Signature recorded.", wait: 5
    within("tbody tr", text: "Vehicle Use Protocol Agreement") do
      assert_text "Signed"
      assert_text @admin.callsign
      click_link "Delete Signature"
    end

    assert_selector "dialog[open]", text: "Delete Signature"
    assert_selector "dialog[open]",
                    text: "Delete #{@target.callsign}'s signature on the Vehicle Use Protocol Agreement? " \
                          "This cannot be undone."
    assert_selector "dialog[open] button.btn-error", text: "Delete Signature"
    accept_confirm_dialog

    assert_text "Signature deleted.", wait: 5
    within("tbody tr", text: "Vehicle Use Protocol Agreement") do
      assert_link "Record Signature"
    end
  end

  private

  def ensure_role(id, title)
    role = Role.find_or_initialize_by(id:)
    role.title = title
    role.save!
  end

  def grant_role(person, role_id)
    PersonRole.find_or_create_by!(person_id: person.id, role_id:)
  end
end
